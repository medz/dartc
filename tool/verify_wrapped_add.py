"""Prove the two native step bodies against their Dart return value.

The emitter can set flags on the immediately preceding addition when its SSA
result is the left operand of a signed comparison with zero. For native int
(src/sdk/std/lib/core/int.dart) the sum wraps at 64 bits. N is its sign and
signed overflow changes V. Check both paths from the actual AArch64 argument
registers to the return, including the branch target or selected register.
"""

import argparse
import re
import struct
import subprocess
import tempfile
from pathlib import Path

import z3


def disassemble(obj):
    listing = subprocess.check_output(
        ["xcrun", "llvm-objdump", "-d", "--disassemble-symbols=_step", obj], text=True
    )
    code = {}
    for addr, word, op, operands in re.findall(
        r"^\s*([0-9a-f]+):\s+([0-9a-f]{8})\s+(\S+)[ \t]*([^\n]*)$", listing, re.M
    ):
        args = operands.split(" <", 1)[0].strip().split(", ")
        code[int(addr, 16)] = (int(word, 16), op, args)
    if not code:
        raise ValueError(f"no A64 instructions for _step in {obj}")
    return code


def returned(code, x, y):
    """Execute the acyclic integer fragment, with x0/x1 as signed C arguments."""
    def walk(pc, regs, flags, seen):
        if pc in seen:
            raise ValueError(f"loop outside the proof at {pc:#x}")
        _, op, args = code[pc]
        after = seen | {pc}
        if op == "ret" and args == [""]:
            return regs["x0"]
        if op == "b":
            return walk(int(args[0], 16), regs, flags, after)
        if op.startswith("b."):
            return z3.If(flags[op[2:]], walk(int(args[0], 16), regs, flags, after),
                         walk(pc + 4, regs, flags, after))
        if op == "adds":
            dest, left, right = args
            a, b = regs[left], regs[right]
            value = a + b
            n = value < 0
            v = z3.And((a < 0) == (b < 0), (a < 0) != n)
            flags = {"mi": n, "pl": z3.Not(n), "lt": n != v, "ge": n == v}
        elif op == "csel":
            dest, yes, no, cond = args
            value = z3.If(flags[cond], regs[yes], regs[no])
        elif op == "mov":
            dest, src = args
            value = regs[src]
        else:
            raise ValueError(f"instruction outside the proof at {pc:#x}: {op}")
        if not re.fullmatch(r"x(?:[12]?\d|30)", dest):
            raise ValueError(f"not a 64-bit register: {dest}")
        return walk(pc + 4, {**regs, dest: value}, flags, after)

    return walk(min(code), {"x0": x, "x1": y}, {}, set())


def query(code):
    x, y = z3.BitVecs("x y", 64)
    solver = z3.SolverFor("QF_BV")
    solver.add(returned(code, x, y) != z3.If(x + y < 0, y, x + y))
    return solver, x, y


def replay(obj, code, work):
    # Replace only the conditional instruction of the actual relocatable object.
    (pc, (word, op, args)), = [(p, ins) for p, ins in code.items()
                                if ins[1] == "csel" or ins[1].startswith("b.")]
    shift = 12 if op == "csel" else 0
    cond = (word >> shift) & 15
    if cond not in (4, 5):  # MI, PL
        raise ValueError(f"expected a sign condition at {pc:#x}: {op} {args}")
    headers = subprocess.check_output(["otool", "-l", obj], text=True)
    section = re.search(r"sectname __text\s+segname __TEXT\s+addr (\S+)\s+size \S+\s+offset (\d+)", headers)
    addr, offset = section.groups()
    at = int(offset) + pc - int(addr, 16)
    data = bytearray(obj.read_bytes())
    if struct.unpack_from("<I", data, at)[0] != word:
        raise ValueError("disassembly and section bytes disagree")
    struct.pack_into("<I", data, at, word ^ (15 << shift))  # LT, GE
    mutant = work / "mutant.o"
    mutant.write_bytes(data)
    solver, x, y = query(disassemble(mutant))
    solver.add(y == 1)
    if solver.check() != z3.sat:
        raise ValueError("the LT mutation lost its overflow witness")
    a, b = (solver.model().eval(v).as_signed_long() for v in (x, y))
    caller = work / "caller"
    subprocess.run(["cc", "-I", obj.parent, "test/driver/integer_steps.c", mutant, "-o", caller], check=True)
    def result(binary):
        return int(subprocess.check_output([binary, str(a), str(b)], text=True).split()[1])
    good, bad = result(obj.parent / "caller"), result(caller)
    if (good, bad) != (b, -(1 << 63)):
        raise ValueError(f"witness {a}, {b}: original {good}, mutation {bad}")
    print(f"  LT/GE: sat; native step({a}, {b}) returned {bad}, expected {good}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--replay", action="store_true", help="link and run the solver's mutation witness")
    args = parser.parse_args()
    if z3.get_version()[:3] != (4, 13, 4):
        raise SystemExit("requires z3-solver 4.13.4.0")
    for mode in ("false", "true"):
        obj = Path(f"build/test/integer_steps/mir-{mode}/integer_steps.o")
        code = disassemble(obj)
        solver, x, y = query(code)
        status = solver.check()
        if status == z3.sat:
            model = solver.model()
            a, b = (model.eval(v, model_completion=True).as_signed_long() for v in (x, y))
            raise SystemExit(f"{obj}: incorrect step({a}, {b}); replay: {obj.parent}/caller {a} {b}")
        if status != z3.unsat:
            raise SystemExit(f"{obj}: incomplete proof: {solver.reason_unknown()}")
        print(f"{obj}: unsat ({len(code) * 4} bytes)")
        if args.replay:
            with tempfile.TemporaryDirectory() as work:
                replay(obj, code, Path(work))
