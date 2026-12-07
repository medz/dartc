"""Measure the macOS ARM64 compiler on the same resolved Dart input."""

import argparse
import hashlib
import json
import os
import statistics
import subprocess
import tempfile
from pathlib import Path

from phase import REPO, quantity, sample_phase


def report(copies, rounds):
    median = statistics.median
    rss = [(1, "B"), (1024, "KiB"), (1024**2, "MiB"), (1024**3, "GiB")]
    times = [(1, "µs"), (1000, "ms"), (1000000, "s")]
    repeat = len(rounds[0]) - 1
    for slot in range(repeat + 1):
        rows = [r[slot] for r in rounds]
        elapsed = quantity(median(v["micros"] for v in rows), times)
        peak = quantity(median(v["peakRss"] for v in rows), rss)
        growth = quantity(median(v["peakRss"] - v["startRss"] for v in rows), rss)
        changes = [100 * (r[slot]["micros"] / r[0]["micros"] - 1) for r in rounds]
        change = (f"±{median(map(abs, changes)):.1f}%" if slot == repeat
                  else f"{median(changes):+.1f}%")
        requested, used = rows[0]["workers"], rows[0]["usedWorkers"]
        label = str(used) if used == requested else f"{requested} → {used}"
        if slot == repeat:
            label = "1 (A/A)"
        print(f"| {copies * 4} | {label} | {elapsed} | {change} | {peak} | {growth} |",
              flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sdk", type=Path, help="Dart SDK directory")
    parser.add_argument("--copies", type=int, nargs="+", default=[1, 16, 128, 1024, 4096])
    parser.add_argument("--rounds", type=int, default=14)
    parser.add_argument("--raw", type=Path, help="write individual runs in execution order")
    args = parser.parse_args()
    if min(args.copies) < 1 or args.rounds < 1:
        parser.error("copies and rounds must be positive")
    sdk = args.sdk.resolve()
    settings = list(dict.fromkeys([1, 2, 4, 8, os.cpu_count() or 1, "auto"])) + [1]
    samples = []
    with tempfile.TemporaryDirectory() as directory:
        binary, output = (Path(directory) / name for name in ("workers", "workers.o"))
        subprocess.run([sdk / "bin/dart", "compile", "exe",
                        "--packages=.dart_tool/package_config.json", "bench/compiler/workers.dart",
                        "-o", binary], cwd=REPO, check=True)
        print("| Functions | Workers | AST → object | Paired time | Peak RSS | Growth |")
        print("| ---: | ---: | ---: | ---: | ---: | ---: |")
        for copies in args.copies:
            reference = None
            rounds = []
            for n in range(args.rounds):
                row = {}
                direction = -1 if n // len(settings) % 2 else 1
                for pos in range(len(settings)):
                    slot = (n + direction * pos) % len(settings)
                    workers = settings[slot]
                    result = sample_phase([binary, sdk, str(copies), str(workers), output])
                    result.update(workers=workers, copies=copies,
                                  sha256=hashlib.sha256(output.read_bytes()).hexdigest())
                    reference = reference or result["sha256"]
                    if result["sha256"] != reference:
                        raise RuntimeError(f"Different object with {workers} workers")
                    row[slot] = result
                    samples.append(dict(result, round=n, slot=slot))
                rounds.append(row)
            report(copies, rounds)
    if args.raw:
        args.raw.parent.mkdir(parents=True, exist_ok=True)
        args.raw.write_text(json.dumps(samples, indent=2) + "\n")


if __name__ == "__main__":
    main()
