"""Read the relocatable ELF produced by the provider release build."""
import struct


def string(data, start):
    return data[start:data.index(0, start)].decode()


class Elf:
    def __init__(self, image, data):
        self.image = image
        self.data = data
        if data[:6] != b"\x7fELF\x02\x01":
            raise ValueError("Expected a little-endian ELF64 object")
        kind, self.machine = struct.unpack_from("<HH", data, 16)
        if kind != 1 or self.machine != {"linux_x64": 62, "linux_arm64": 183}[image.target]:
            raise ValueError("Wrong ELF target or file type")
        offset, = struct.unpack_from("<Q", data, 40)
        stride, count, strings = struct.unpack_from("<HHH", data, 58)
        self.sections = [struct.unpack_from("<IIQQQQIIQQ", data, offset + i * stride)
                         for i in range(count)]
        self.names = [string(data, self.sections[strings][4] + s[0]) for s in self.sections]
        self.places = {}
        self.targets = {}

    def allocate(self):
        # Some assemblers put constant pointer tables in ordinary rodata.
        pointers = set()
        for header in self.sections:
            if header[1] == 4:
                for _, info, _ in self.relas(header):
                    if info & 0xffffffff == (257 if self.machine == 183 else 1):
                        pointers.add(header[7])
        for idx, (name, section) in enumerate(zip(self.names, self.sections)):
            _, kind, flags, _, start, size, _, _, align, _ = section
            if not flags & 2 or not size:
                continue
            if kind not in (1, 8) or flags & 0x400:
                raise ValueError(f"Unsupported allocated ELF section {name}")
            if name.startswith((".eh_frame", ".gcc_except_table")):
                raise ValueError(f"Unexpected unwind section {name}")
            if idx in pointers and not flags & 1 or name.startswith(".data.rel.ro"):
                area = 1
            else:
                area = 2 if flags & 1 else 0
            content = bytes(size) if kind == 8 else self.data[start:start + size]
            self.places[idx] = self.image.append(area, content, max(align, 1))
        for header in self.sections:
            if header[1] == 2:
                for i in range(header[5] // 24):
                    sym = struct.unpack_from("<IBBHQQ", self.data, header[4] + i * 24)
                    if sym[0] and string(self.data, self.sections[header[6]][4] + sym[0]) == "dartc_boringssl_symbol":
                        self.image.entry = self.places[sym[3]][1] + sym[4]

    def symbol(self, table, idx):
        key = table, idx
        if key in self.targets:
            return self.targets[key]
        header = self.sections[table]
        name, info, _, section, offset, _ = struct.unpack_from(
            "<IBBHQQ", self.data, header[4] + idx * 24)
        if section == 0:
            value = self.image.external(string(self.data, self.sections[header[6]][4] + name),
                                        weak=info >> 4 == 2)
        else:
            if section not in self.places:
                raise ValueError(f"Referenced ELF section {section} has no storage")
            area, base = self.places[section]
            value = area, offset + base
        self.targets[key] = value
        return value

    def relas(self, section):
        for off in range(section[4], section[4] + section[5], 24):
            yield struct.unpack_from("<QQq", self.data, off)

    def relocate(self):
        arm = {257: "absolute64", 261: "distance32", 275: "page21",
               277: "pageOffset12", 278: "pageOffset12", 282: "call26",
               283: "call26", 284: "pageOffset12", 285: "pageOffset12",
               286: "pageOffset12", 299: "pageOffset12", 311: "page21",
               312: "pageOffset12"}
        x64 = {1: "absolute64", 2: "relative32", 4: "call32",
               9: "relative32", 41: "relative32", 42: "relative32"}
        arch = arm if self.machine == 183 else x64
        for header in self.sections:
            if header[1] != 4 or header[7] not in self.places:
                continue
            area, base = self.places[header[7]]
            for offset, info, addend in self.relas(header):
                number, type_id = info >> 32, info & 0xffffffff
                target = self.symbol(header[6], number)
                kind = arch[type_id]
                if ((self.machine == 183 and type_id in (311, 312)) or
                    (self.machine == 62 and type_id in (9, 41, 42))):
                    target = self.image.got(target)
                if self.machine == 62 and kind != "absolute64":
                    if area == target[0] and type_id == 2:
                        kind = "distance32"
                    else:
                        addend += 4  # dartc measures from the end of the field.
                self.image.relative(kind, area, base + offset, target, addend)


def read_elf(image, data):
    obj = Elf(image, data)
    obj.allocate()
    obj.relocate()
