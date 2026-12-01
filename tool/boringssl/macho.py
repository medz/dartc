"""Read the relocatable ARM64 Mach-O produced by the provider release build."""
import struct


def signed(value, width):
    return value - (1 << width) if value & (1 << (width - 1)) else value


class Macho:
    def __init__(self, image, data):
        self.image = image
        self.data = data
        magic, cpu, _, kind, count = struct.unpack_from("<IIIII", data)
        if (magic, cpu, kind) != (0xfeedfacf, 0x0100000c, 1):
            raise ValueError("Expected a relocatable arm64 Mach-O")
        offset = 32
        self.places = {}
        self.headers = []
        self.targets = {}
        for _ in range(count):
            cmd, size = struct.unpack_from("<II", data, offset)
            if cmd == 0x19:
                sections, = struct.unpack_from("<I", data, offset + 64)
                for i in range(sections):
                    self.headers.append(struct.unpack_from("<16s16sQQIIIIIIII",
                                                           data, offset + 72 + i * 80))
            if cmd == 2:
                self.symbols, self.count, self.strings, _ = struct.unpack_from("<IIII", data, offset + 8)
            offset += size

    def allocate(self):
        for i, header in enumerate(self.headers, 1):
            sect, seg = (s.split(b"\0")[0].decode() for s in header[:2])
            address, size, file, power = header[2:6]
            if seg == "__LD" or sect in ("__eh_frame", "__gcc_except_tab"):
                continue
            if seg == "__TEXT":
                area = 0
            elif sect == "__const" and seg in ("__DATA", "__DATA_CONST"):
                area = 1
            elif seg == "__DATA" and sect in ("__data", "__bss", "__common"):
                area = 2
            else:
                raise ValueError(f"Unsupported Mach-O section {seg},{sect}")
            content = bytes(size) if header[8] & 255 == 1 else self.data[file:file + size]
            area, base = self.image.append(area, content, 1 << power)
            self.places[i] = area, base - address
        for i in range(self.count):
            name, ty, _, _, _ = self.nlist(i)
            if ty & 0xe == 0xe and self.name(name) == "_dartc_boringssl_symbol":
                self.image.entry = self.symbol(i)[1]

    def nlist(self, idx):
        return struct.unpack_from("<IBBHQ", self.data, self.symbols + 16 * idx)

    def name(self, start):
        return self.data[self.strings + start:self.data.index(0, self.strings + start)].decode()

    def symbol(self, idx):
        if idx in self.targets:
            return self.targets[idx]
        name, kind, section, _, value = self.nlist(idx)
        if kind & 0xe == 0xe:
            area, delta = self.places[section]
            result = area, value + delta
        elif kind & 0xe == 0:
            label = self.name(name)
            if not label.startswith("_"):
                raise ValueError(f"Unexpected Mach-O external {label}")
            result = self.image.external(label[1:])
        else:
            raise ValueError(f"Unexpected Mach-O nlist type {kind}")
        self.targets[idx] = result
        return result

    def relocate(self):
        kinds = {0: "absolute64", 2: "call26", 3: "page21", 4: "pageOffset12",
                 5: "page21", 6: "pageOffset12"}
        for i, header in enumerate(self.headers, 1):
            if i not in self.places:
                continue
            area, delta = self.places[i]
            base = header[2] + delta
            extra = 0
            for off in range(header[6], header[6] + 8 * header[7], 8):
                offset, info = struct.unpack_from("<II", self.data, off)
                ty, symbol = info >> 28, info & 0xffffff
                if ty == 10:
                    extra = signed(symbol, 24)
                    continue
                if not info & (1 << 27):
                    raise ValueError(f"Unexpected Mach-O section relocation {ty}")
                target = self.symbol(symbol)
                if ty in (5, 6):
                    target = self.image.got(target)
                if ty == 0:
                    extra += struct.unpack_from("<q", self.image.sections[area], base + offset)[0]
                self.image.relative(kinds[ty], area, base + offset, target, extra)
                extra = 0


def read_macho(image, data):
    obj = Macho(image, data)
    obj.allocate()
    obj.relocate()
