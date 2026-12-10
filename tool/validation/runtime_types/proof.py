"""Check the actual A64 leaf against the source predicate and the size control."""

import argparse
from pathlib import Path
import re
import struct
import subprocess

import z3

CMP, CSET, RET = 0xeb01001f, 0x9a9fa7e0, 0xd65f03c0


def prove_partition():
    # One inductive split of _selectByTag. The input is any witnessed index
    # in a nonempty sorted range. Each child is correct on its own range.
    lo, mid, hi, k, i, j = z3.Ints("lo mid hi k i j")
    tags = z3.Array("tags", z3.IntSort(), z3.IntSort())
    member = z3.Array("member", z3.IntSort(), z3.BoolSort())
    left, right = (z3.Array(name, z3.IntSort(), z3.BoolSort()) for name in ("left", "right"))
    ordered = z3.ForAll([i, j], z3.Implies(z3.And(lo <= i, i < j, j < hi), tags[i] < tags[j]))
    tag = tags[k]
    solver = z3.Solver()
    solver.add(lo <= k, k < hi, lo < mid, mid < hi, ordered)
    for a, b, child in [(lo, mid, left), (mid, hi, right)]:
        solver.add(z3.ForAll(i, z3.Implies(z3.And(a <= i, i < b),
                                           child[tags[i]] == member[tags[i]])))
    solver.add(z3.If(tag < tags[mid], left[tag], right[tag]) != member[tag])
    if solver.check() != z3.unsat:
        raise RuntimeError("invalid partition")
    # A homogeneous range can return its first answer without reading the tag.
    solver = z3.Solver()
    solver.add(lo <= k, k < hi,
               z3.ForAll(i, z3.Implies(z3.And(lo <= i, i < hi),
                                       member[tags[i]] == member[tags[lo]])),
               member[tag] != member[tags[lo]])
    if solver.check() != z3.unsat:
        raise RuntimeError("invalid homogeneous leaf")
    print("ordered witness partition and homogeneous leaves proved")


def prove(words):
    cmp, cset, ret = words
    if (cmp & ~0x1f0000) != (CMP & ~0x1f0000) or (cmp >> 16 & 31) not in (0, 1):
        raise ValueError("unexpected SUBS operands")
    if (cset & ~0xf000) != (CSET & ~0xf000) or (cset >> 12 & 15) not in (10, 11):
        raise ValueError("unexpected CSINC operands")
    if ret != RET:
        raise ValueError("return register is not x30")
    a, b = z3.BitVecs("a b", 64)
    rhs = (a, b)[cmp >> 16 & 31]
    diff = a - rhs
    sign = lambda n: z3.Extract(63, 63, n)
    overflow = z3.And(sign(a) != sign(rhs), sign(diff) != sign(a))
    lt = z3.Xor(sign(diff) == 1, overflow)
    # CSINC x0,xzr,xzr,GE gives zero on GE and one otherwise.
    bit = lt if cset >> 12 & 15 == 10 else z3.Not(lt)
    s = z3.Solver()
    s.add(z3.If(bit, 1, 0) != z3.If(a < b, 1, 0))
    answer = s.check()
    if answer == z3.unknown:
        raise RuntimeError(s.reason_unknown())
    return None if answer == z3.unsat else s.model()


def text_words(obj):
    header = subprocess.check_output(["otool", "-l", obj], text=True)
    section = re.search(r"sectname __text\s+segname __TEXT\s+addr \S+\s+size (\S+)\s+offset (\d+)", header)
    if not section or int(section[1], 16) != 12:
        raise ValueError("expected one 12-byte text section")
    return struct.unpack_from("<III", obj.read_bytes(), int(section[2]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("object", type=Path)
    parser.add_argument("control", type=Path)
    options = parser.parse_args()
    prove_partition()
    words = text_words(options.object)
    if prove(words) is not None or options.object.read_bytes() != options.control.read_bytes():
        raise SystemExit("machine-code theorem or whole-object comparison failed")
    for label, variant in [("same input", (CMP ^ (1 << 16), CSET, RET)),
                           ("inverse condition", (CMP, CSET ^ (1 << 12), RET))]:
        counterexample = prove(variant)
        if counterexample is None:
            raise RuntimeError(f"undetected mutation: {label}")
        print(f"{label} rejected: {counterexample}")
    print(f"all 2^128 inputs; {options.object.stat().st_size} object bytes equal the control")


if __name__ == "__main__":
    main()
