"""Normalize the pinned provider object for dartc's image writers."""
import argparse
import json
from pathlib import Path
import struct
import zlib

from elf import read_elf
from macho import read_macho


def align(value, boundary):
    return (value + boundary - 1) & -boundary


def _uint(value):
    data = bytearray()
    while value >= 128:
        data.append((value & 127) | 128)
        value >>= 7
    data.append(value)
    return data


def _signed(value):
    return value * 2 if value >= 0 else -value * 2 - 1


def _references(rows, code):
    kinds = ("call26", "page21", "pageOffset12", "call32", "relative32")
    result = bytearray()
    offset = 0
    addends = {}
    for at, *kind, symbol, addend in sorted(rows):
        advance = at - offset
        key = advance << 3 | kinds.index(kind[0]) if code else _signed(advance)
        result.extend(_uint(key))
        result.extend(_uint(symbol))
        result.extend(_uint(_signed(addend - addends.get(symbol, 0))))
        offset = at
        addends[symbol] = addend
    return result


def pack_sections(header, sections, relocations, references):
    # Lengths delimit raw sections and the byte offsets refer to uncompressed code.
    chunks = [json.dumps(header, separators=(",", ":")).encode(), *sections,
              _references(relocations, True),
              *(_references(table, False) for table in references)]
    packed = bytearray()
    for chunk in chunks:
        packed.extend(_uint(len(chunk)))
        packed.extend(chunk)
    stream = zlib.compressobj(9, wbits=-15)
    return stream.compress(packed) + stream.flush()


class Image:
    """One page-aligned code area and two independently relocatable data areas."""

    def __init__(self, target):
        self.target = target
        self.sections = [bytearray() for _ in range(3)]
        self.references = [[], []]
        self.relocations = []
        self.imports = {}
        self.weak = set()
        self.slots = {}
        self.entry = None

    def append(self, area, content, boundary):
        if boundary > 4096:
            raise ValueError(f"Unsupported alignment {boundary}")
        section = self.sections[area]
        offset = align(len(section), boundary)
        section.extend(bytes(offset - len(section)))
        section.extend(content)
        return area, offset

    def external(self, name, weak=False):
        if weak:
            self.weak.add(name)
        return self.imports.setdefault(name, len(self.imports) + 3), 0

    def pointer(self, area, offset, target, addend):
        if not area:
            raise ValueError("Absolute pointer in executable code")
        index, within = target
        self.references[area - 1].append([offset, index, within + addend])
        struct.pack_into("<Q", self.sections[area], offset, 0)

    def got(self, target):
        slot = self.slots.get(target)
        if slot is None:
            slot = self.append(1, bytes(8), 8)
            self.pointer(*slot, target, 0)
            self.slots[target] = slot
        return slot

    def relative(self, kind, area, at, target, addend=0):
        index, within = target
        value = within + addend
        if kind == "absolute64":
            self.pointer(area, at, target, addend)
            return
        if kind == "distance32":
            if index != area:
                raise ValueError("Cross-section jump table")
            struct.pack_into("<i", self.sections[area], at, value - at)
            return
        if area != 0:
            raise ValueError(f"Instruction relocation {kind} outside code")
        code = self.sections[0]
        word = struct.unpack_from("<I", code, at)[0]
        masks = {"page21": 0x60ffffe0, "pageOffset12": 0x003ffc00,
                 "call26": 0x03ffffff, "relative32": 0xffffffff,
                 "call32": 0xffffffff}
        word &= ~masks[kind]
        if index != 0:
            self.relocations.append([at, kind, index, value])
        elif kind == "page21":
            delta = (value >> 12) - (at >> 12)
            word |= (delta & 3) << 29 | ((delta >> 2) & 0x7ffff) << 5
        elif kind == "pageOffset12":
            if word & 0x3b000000 == 0x39000000:
                shift = 4 if word & 0x04800000 == 0x04800000 else word >> 30
            else:
                shift = 0
            if value % (1 << shift):
                raise ValueError("Unaligned page-relative load")
            word |= ((value & 4095) >> shift) << 10
        elif kind == "call26":
            delta = value - at
            if delta % 4 or abs(delta) >= 1 << 27:
                raise ValueError("Branch out of reach")
            word |= (delta >> 2) & 0x03ffffff
        else:
            word = (value - at - 4) & 0xffffffff
        struct.pack_into("<I", code, at, word)

    def pack(self):
        if self.entry is None:
            raise ValueError("Missing TLS entry")
        libraries = {}
        for symbol in self.imports:
            if self.target == "macos_arm64" and symbol.startswith(("_Z", "__cxa_", "__gxx_")):
                libraries[symbol] = "/usr/lib/libc++.1.dylib"
            if self.target.startswith("linux_") and symbol.startswith("_Z"):
                raise ValueError(f"Unlinked C++ runtime function {symbol}")
        notices = (Path(__file__).parent / "LICENSE-BoringSSL").read_bytes()
        if self.target.startswith("linux_"):
            notices += b"\n" + (Path(__file__).parent / "LICENSE-GCC").read_bytes()
        text = self.sections[0] + b"\0" + notices + b"\0"
        text.extend(bytes(-len(text) % 16))
        header = dict(target=self.target, alignment=4096, entry=self.entry,
                      imports=list(self.imports), libraries=libraries,
                      weak=sorted(self.weak))
        return pack_sections(header, [text, *self.sections[1:]],
                             self.relocations, self.references)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=["linux_x64", "linux_arm64", "macos_arm64"])
    parser.add_argument("object", type=Path)
    parser.add_argument("asset", type=Path)
    args = parser.parse_args()
    image = Image(args.target)
    reader = read_macho if args.target == "macos_arm64" else read_elf
    reader(image, args.object.read_bytes())
    args.asset.write_bytes(image.pack())
