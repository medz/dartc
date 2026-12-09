"""Check direct calls, tail calls and exceptional blocks of the named ARM64 allocator."""

import bisect
import re
import subprocess
import sys
from collections import deque


def check(binary):
    def dump(*options):
        return subprocess.check_output(["xcrun", "llvm-objdump", *options, binary], text=True)

    listing = dump("-d", "--no-show-raw-insn")
    functions = {int(at, 16): name for at, name in re.findall(r"^(\w+) <(.+)>:$", listing, re.M)}
    instructions = {int(at, 16): (op, args.split(";", 1)[0].strip())
                    for at, op, args in re.findall(r"^\s*([\da-f]+):[ \t]+(\S+)([^\n]*)", listing, re.M)}
    bindings = {int(at, 16): symbol for at, symbol in re.findall(
        r"__got\s+(0x[\da-f]+)\s+bind ptr\s+0\s+libSystem\s+(\S+)", dump("--macho", "--bind")
    )}
    # Mach-O's import veneers have no symbols. Resolve their actual GOT slots.
    for pc, (op, args) in instructions.items():
        page = re.fullmatch(r"x16, (0x[\da-f]+)", args)
        if op != "adrp" or not page:
            continue
        load, address = instructions.get(pc + 4, ("", ""))
        slot = re.fullmatch(r"x16, \[x16(?:, #(0x[\da-f]+))?\]", address)
        if load == "ldr" and slot and instructions.get(pc + 8) == ("br", "x16"):
            imported = bindings[int(page[1], 16) + int(slot[1] or "0", 16)]
            functions[pc] = f"libSystem.{imported}"
    starts = sorted(functions)
    def owner(pc):
        return functions[starts[bisect.bisect_right(starts, pc) - 1]]

    root = ".allocate"
    entry, = [at for at, name in functions.items() if name == root]
    pending = deque([(entry, (root,))])
    seen = set()
    while pending:
        pc, path = pending.popleft()
        if pc in seen:
            continue
        seen.add(pc)
        op, args = instructions[pc]
        if op in {"ret", "brk"}:
            continue
        if op in {"blr", "br"}:
            raise ValueError("allocator effect: " + " -> ".join((*path, f"{op} {args} at {pc:#x}")))
        if op != "b":
            pending.append((pc + 4, path))
        if op in {"bl", "b", "cbz", "cbnz", "tbz", "tbnz"} or op.startswith("b."):
            target = int(re.search(r"(0x[\da-f]+)\s+<", args)[1], 16)
            name = owner(target)
            if target in functions:
                if name in {"libSystem._mmap", "libSystem._munmap", "libSystem._bzero"}:
                    continue
                if re.fullmatch(r"dart\.\d+\.(throw OutOfMemoryError|afterCollection)", name):
                    continue
                if target == entry or name in {".throw", ".stackOverflow"} or name.startswith("libSystem."):
                    raise ValueError("allocator effect: " + " -> ".join((*path, name)))
            pending.append((target, path if name == path[-1] else (*path, name)))
    print(f"checked {len({owner(pc) for pc in seen})} allocator functions")


if __name__ == "__main__":
    check(sys.argv[1])
