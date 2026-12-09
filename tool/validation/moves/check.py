"""Check the allocator's parallel assignment against LLVM's reading of the object."""

import argparse
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
MASK = (1 << 64) - 1


def output(*cmd, **kwargs):
    return subprocess.check_output(cmd, text=True, **kwargs)


def edge(obj):
    listing = output("xcrun", "llvm-objdump", "-d", "--disassemble-symbols=_rotate", obj)
    code = {int(pc, 16): (int(word, 16), op, args.split(";", 1)[0].strip())
            for pc, word, op, args in re.findall(
                r"^\s*([0-9a-f]+):\s+([0-9a-f]{8})\s+(\S+)[ \t]*([^\n]*)$", listing, re.M)}
    def target(args):
        return int(re.search(r"(0x[0-9a-f]+) <", args)[1], 16)
    (end, header), = [(pc, target(args)) for pc, (_, op, args) in code.items()
                      if op == "b" and target(args) < pc]
    _, op, args = code[header]
    if op != "cbnz":
        raise ValueError(f"expected the loop condition at {header:#x}: {op} {args}")
    begin = target(args)
    return begin, [code[pc] for pc in range(begin, end, 4)]


def decode(code):
    """Collapse a contiguous MOV-wide literal and keep every register/slot assignment."""
    moves = []
    i = 0
    while i < len(code):
        _, op, args = code[i]
        i += 1
        if op == "nop":
            continue
        if op == "mov":
            dst, src = args.split(", ")
            if src.startswith("#"):
                src = int(src[1:], 0) & MASK
                while i < len(code) and code[i][1] == "movk":
                    reg, imm, shift = code[i][2].split(", ")
                    if reg != dst:
                        raise ValueError(f"non-contiguous literal: {code[i]}")
                    bits = int(shift.removeprefix("lsl #"), 0)
                    src = src & ~(0xffff << bits) | int(imm[1:], 0) << bits
                    i += 1
        elif op in {"ldr", "str"}:
            match = re.fullmatch(r"(x\d+), \[sp(?:, #(0x[\da-f]+|\d+))?\]", args)
            if not match or int(match[2] or "0", 0) % 8:
                raise ValueError(f"unsupported stack access: {op} {args}")
            reg, slot = match[1], f"s{int(match[2] or '0', 0) // 8}"
            dst, src = (reg, slot) if op == "ldr" else (slot, reg)
        else:
            raise ValueError(f"unsupported move instruction: {op} {args}")
        moves.append((dst, src))
    return moves


def lean_list(moves):
    def loc(name):
        if re.fullmatch(r"x(?:[0-9]|[12][0-9]|30)", name):
            return int(name[1:])
        if re.fullmatch(r"s\d+", name):
            return 32 + int(name[1:])
        raise ValueError(f"unknown A64 location: {name}")
    return "[" + ",".join(
        f"⟨{loc(dst)}, " + (f".lit {src}" if isinstance(src, int) else f".loc {loc(src)}") + "⟩"
        for dst, src in moves) + "]"


def controls(code, plan):
    words = [row[0] for row in code]
    restore_reg = next(i for i, (_, op, arg) in enumerate(code)
                       if op == "mov" and arg.endswith(", x16"))
    restore_slot = next(i for i, (_, op, arg) in enumerate(code) if i and op == "str"
                        and arg.startswith("x16, [sp") and code[i-1][1] == "str"
                        and code[i-1][2].startswith("x17, [sp"))
    for label, index in (("register swap", restore_reg), ("stack cycle", restore_slot)):
        yield label, words[:index] + [0xd503201f] + words[index + 1:]  # NOP the restore.
    dest, = [d for d, s in plan if s == 0 and d.startswith("x")]
    at = next(i for i, (_, op, arg) in enumerate(code) if op == "mov" and arg.startswith(dest + ", #"))
    yield "early constant", [words[at], *words[:at], *words[at + 1:]]


def expected(plan, argument):
    initial = [argument, *range(1, len(plan))]
    if argument:
        old = {dst: value for (dst, _), value in zip(plan, initial)}
        initial = [src if isinstance(src, int) else old[src] for _, src in plan]
    result = 0
    for value in initial:
        result = (result * 2 + value) & MASK
    return result


def check(work, lean, dart):
    version = output(lean, "--version")
    if "version 4.34.1," not in version:
        raise ValueError(version)
    subprocess.run([dart, ROOT / "pub/dartc_aarch64/tool/parallel_moves.dart", work], cwd=ROOT, check=True)
    kernel = [lean, "-DwarningAsError=true"]
    subprocess.run([*kernel, "-o", work / "ParallelMoves.olean", "ParallelMoves.lean"], cwd=HERE, check=True)
    obj = work / "moves.o"
    plan = json.loads((work / "plan.json").read_text())
    pc, code = edge(obj)
    headers = output("otool", "-l", obj)
    section = re.search(r"sectname __text\s+segname __TEXT\s+addr (\S+)\s+size \S+\s+offset (\d+)", headers)
    start = int(section[2]) + pc - int(section[1], 16)
    image = obj.read_bytes()
    original = [x[0] for x in code]
    if list(struct.unpack_from(f"<{len(code)}I", image, start)) != original:
        raise ValueError("LLVM listing disagrees with Mach-O text")
    caller = work / "caller.c"
    caller.write_text('#include <stdint.h>\n#include <inttypes.h>\n#include <stdio.h>\n'
                      'extern uint64_t rotate(uint64_t);\nint main(void) {\n'
                      'printf("%" PRIu64 "\\n%" PRIu64 "\\n", rotate(0), rotate(41)); }\n')
    untaken, taken = (expected(plan, n) for n in (0, 41))
    lines = ["import ParallelMoves", "open ParallelMoves", "def plan : List Move := " + lean_list(plan)]
    for i, (label, words) in enumerate([("emitted", original), *controls(code, plan)]):
        patched = bytearray(image)
        struct.pack_into(f"<{len(words)}I", patched, start, *words)
        obj.write_bytes(patched)
        _, decoded = edge(obj)
        lines.append(f"example : accepts plan {lean_list(decode(decoded))} = "
                     + ("true" if i == 0 else "false") + " := by decide")
        binary = work / "caller"
        subprocess.run(["cc", "-Wall", "-Werror", caller, obj, "-o", binary], check=True)
        control, result = map(int, output(binary, timeout=10).split())
        if control != untaken or (result == taken) != (i == 0):
            raise ValueError(f"{label}: expected {untaken}, {taken} on the original, got {control}, {result}")
        print(f"{label}: untaken {control}, taken {result}")
    cert = work / "Check.lean"
    cert.write_text("\n".join(lines) + "\n")
    subprocess.run([*kernel, cert], cwd=work, env={**os.environ, "LEAN_PATH": str(work)}, check=True)
    print(f"Lean checked {len(plan)} destinations, {len(code) * 4} emitted bytes and three negative controls")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lean", default="lean")
    parser.add_argument("--dart", default="dart")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        check(Path(directory).resolve(), args.lean, args.dart)
