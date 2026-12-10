"""Run held-out Dart programs, then give their native observations to TLC."""

import argparse
import hashlib
import json
from pathlib import Path
import random
import re
import secrets
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
JAR_SHA256 = "28db9aefb82351b746c3d87cfab58a9c82ae704ebcc9ee7544b79e68462d6f1b"


def run(args, **options):
    result = subprocess.run(args, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, **options)
    if result.returncode:
        raise RuntimeError(result.stdout)
    return result.stdout


def cases(rng):
    names = rng.sample(["north", "south", "east", "west", "depth", "count"], 2)
    values = []
    for arg, item in [("int", "salt"), ("String", "'q'"), ("int?", "null"),
                      ("num", "salt"), ("List<int>", "const <int>[]"), ("Never", "")]:
        size = rng.randrange(1, 5) if item else 0
        values.append(("list", arg, size, f"<{arg}>[{', '.join([item] * size)}]"))
    values.append(("null", "", 0, "null"))
    for field in names:
        values.append(("record", field, 0, f"({field}: salt)"))
    rng.shuffle(values)
    targets = [("list", arg, nullable, f"{base}<{arg}>" + ("?" if nullable else ""))
               for base, arg, nullable in [
                   ("List", "int", False), ("List", "int", True),
                   ("Iterable", "num", False), ("List", "String", False),
                   ("List", "int?", False), ("List", "Object", False),
                   ("List", "Object?", False), ("List", "List<num>", False)]]
    targets += [("record", field, False, f"({{num {field}}})") for field in names]
    targets += [("object", "", True, "Object?"), ("null", "", True, "Null")]
    rng.shuffle(targets)
    return values, targets, names


def function(name, target, *, fault="", names=()):
    kind, arg, nullable, dart = target
    tested = dart.replace("<int>", "<String>") if fault == "argument" else dart
    if fault == "field":
        tested = dart.replace(names[0], names[1])
    cast = dart.removesuffix("?") if fault == "nullability" else dart
    # Cast to the record's int field type for the integer-only output channel.
    # The nominal target of the test and cast remains the wider record of num.
    if kind == "list":
        data = "w.length"
    elif kind == "record":
        data = f"w.{arg} as int"
    else:
        data = "42"
    payload = "7" if kind == "null" else f"w == null ? 7 : {data}" if nullable else data
    return f"""int {name}(Object? value) {{
  final yes = value is {tested} ? 1000 : 0;
  final no = value is! {dart} ? 100 : 0;
  try {{
    final w = value as {cast};
    return yes + no + ({payload});
  }} on TypeError {{
    return yes + no - 1;
  }}
}}
"""


def source(values, targets, names, salt):
    faults = {"argument": next(i for i, t in enumerate(targets) if t[3] == "List<int>"),
              "nullability": next(i for i, t in enumerate(targets) if t[3] == "List<int>?"),
              "field": next(i for i, t in enumerate(targets) if t[:2] == ("record", names[0]))}
    bodies = [function(f"check{i}", t) for i, t in enumerate(targets)]
    bodies.extend(function(f, targets[i], fault=f, names=names) for f, i in faults.items())
    select = " : ".join((f"index == {i} ? " if i + 1 < len(values) else "") + v[3]
                        for i, v in enumerate(values))
    calls = [f"print(check{i}(v));" for i in range(len(targets))]
    calls += [f"print({f}(v));" for f in faults]
    bodies.append(f"void main(List<String> args) {{\n  final index = args.length;\n"
                  f"  final salt = index + {salt};\n  final Object? v = {select};\n  "
                  + "\n  ".join(calls) + "\n}\n")
    return "\n".join(bodies), faults


def sequence(items):
    return "<<" + ", ".join(items) + ">>"


def model(directory, java, jar, values, targets, rows, name, salt, bad_column=None):
    args = json.dumps
    vs = sequence(f"[kind |-> {args(k)}, arg |-> {args(a)}, n |-> {salt+i if k == 'record' else n}]"
                  for i, (k, a, n, _) in enumerate(values))
    ts = sequence(f"[kind |-> {args(k)}, arg |-> {args(a)}, nullable |-> {str(q).upper()}]"
                  for k, a, q, _ in targets)
    matrix = sequence(sequence(map(str, row)) for row in rows)
    (directory / "Sample.tla").write_text(
        "---- MODULE Sample ----\nEXTENDS RuntimeTypes\n"
        f"Inputs == {vs}\nQuestions == {ts}\nResults == {matrix}\n====\n")
    (directory / "Sample.cfg").write_text(
        "INIT Init\nNEXT Next\nINVARIANT Agrees\n"
        "CONSTANTS Values <- Inputs Targets <- Questions Observed <- Results\n")
    proc = subprocess.run([java, "-XX:+UseParallelGC", "-cp", jar, "tlc2.TLC",
                           "-workers", "1", "-fp", "0", "-noGenerateSpecTE",
                           "-metadir", directory / name, "Sample.tla"], cwd=directory,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    log = proc.stdout
    if bad_column is None:
        count = 1 + len(values) * len(targets)
        if (proc.returncode or f"{count} distinct states found" not in log or
                "Model checking completed. No error has been found." not in log):
            raise RuntimeError(log)
        print(f"{name}: {count} states, {count - 1} native observations")
    else:
        positions = {k: int(n) for k, n in re.findall(r"/\\ ([vt]) = (\d+)", log)}
        if (proc.returncode != 12 or "Invariant Agrees is violated." not in log
                or positions.get("t") != bad_column + 1):
            raise RuntimeError(log)
        print(f"{name}: rejected at value {positions['v']}, target {positions['t']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("jar", type=Path)
    parser.add_argument("--java", default="java")
    parser.add_argument("--seed", type=int)
    options = parser.parse_args()
    compiler, jar = options.compiler.resolve(), options.jar.resolve()
    if hashlib.sha256(jar.read_bytes()).hexdigest() != JAR_SHA256:
        raise SystemExit("TLC v1.8.0 jar digest mismatch")
    seed = options.seed if options.seed is not None else secrets.randbits(32)
    print(f"seed={seed}", flush=True)
    rng = random.Random(seed)
    values, targets, names = cases(rng)
    salt = rng.randrange(10, 100)
    program, faults = source(values, targets, names, salt)
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        shutil.copy(HERE / "RuntimeTypes.tla", directory)
        dart, exe = directory / "blind.dart", directory / "sample"
        dart.write_text(program)
        for mode, flags in [("on", []), ("off", ["--no-simplify-mir"])]:
            output = run([compiler, dart, "--target=macos-arm64", "--require-ssa",
                          "--report-backend", *flags, "-o", exe])
            if output.strip() != "backend=ssa target=macos-arm64":
                raise RuntimeError(output)
            rows = [list(map(int, run([exe, *(["a"] * i)]).splitlines())) for i in range(len(values))]
            width = len(targets)
            if any(len(row) != width + len(faults) for row in rows):
                raise RuntimeError("incomplete native output")
            model(directory, options.java, jar, values, targets, [r[:width] for r in rows], mode, salt)
            for j, (fault, column) in enumerate(faults.items()):
                changed = [r[:column] + [r[width+j]] + r[column+1:width] for r in rows]
                model(directory, options.java, jar, values, targets, changed, mode + fault, salt, column)


if __name__ == "__main__":
    main()
