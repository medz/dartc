"""Compare two self-built dartc compilers and their macOS ARM64 executables."""

import argparse
import json
import os
import random
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

from phase import REPO, quantity, sample_phase

ORIGINAL = REPO / "test/driver/linked_step.dart"
STREAM = REPO / "bench/native/linked_step_stream.dart"
TIMES = [(1, "µs"), (1000, "ms"), (1_000_000, "s")]
SIZES = [(1, "B"), (1024, "KiB"), (1024**2, "MiB"), (1024**3, "GiB")]


def sample_process(command):
    start = time.perf_counter_ns()
    with subprocess.Popen(command, stdout=subprocess.DEVNULL) as process:
        _, status, usage = os.wait4(process.pid, 0)
        elapsed = time.perf_counter_ns() - start
        process.returncode = os.waitstatus_to_exitcode(status)
        if process.returncode:
            raise subprocess.CalledProcessError(process.returncode, command)
    return {"micros": elapsed / 1000, "peakRss": usage.ru_maxrss}


def paired(label, before, after, rounds, rng):
    commands = {"before": before, "after": after, "repeat": before}
    for command in (before, after):
        sample_process(command)
    rows = []
    for _ in range(rounds):
        order = list(commands)
        rng.shuffle(order)
        rows.append({key: sample_process(commands[key]) for key in order})

    def typical(key, metric, units):
        return quantity(median(row[key][metric] for row in rows), units, 4)

    def changes(key):
        return [100 * (row[key]["micros"] / row["before"]["micros"] - 1) for row in rows]

    change, noise = median(changes("after")), median(map(abs, changes("repeat")))
    print(f"| {label} | {typical('before', 'micros', TIMES)} | {typical('after', 'micros', TIMES)}"
          f" | {change:+.1f}% | {noise:.1f}% | {typical('before', 'peakRss', SIZES)}"
          f" | {typical('after', 'peakRss', SIZES)} |", flush=True)
    return rows


def workloads(directory):
    line = "树🌲abc" * 103 + " END"
    long_source = directory / "long_lines.dart"
    long_source.write_text("""
int emit(int depth) {
  if (depth < 1) {
    print(%s);
    return 1;
  }
  final next = depth + -1;
  return emit(next) + emit(next);
}

void main(List<String> args) {
  emit(args.length < 1 ? 6 : 9);
}
""" % json.dumps(line, ensure_ascii=False), encoding="utf-8")
    args = ["heldout"] * 17
    first = len(args) - 1001
    integers = "".join(f"{max(-1, n)}\n" for n in range(first, first + 8192))
    three = ["one", "two", "three"]
    return [
        (ORIGINAL, [("Zero args", [], b"-1\n"), ("Three args", three, b"2\n")]),
        (STREAM, [("8,192 integer lines", args, integers.encode())]),
        (long_source, [("512 UTF-8 lines", three, ((line + "\n") * 512).encode())]),
    ]


def compile_command(compiler, source, mode, output):
    options = [] if mode == "before" else ["--experimental-ssa"]
    if mode == "off":
        options.append("--no-simplify-mir")
    return [compiler, source, "--target=macos-arm64", *options, "-o", output]


def measure(args, directory):
    rng = random.Random(279)
    versions = {"before": args.baseline, "off": args.candidate, "on": args.candidate}
    trials = {}
    print("| Workload | Before | After | Paired time | A/A | RSS before | RSS after |"
          "\n| --- | ---: | ---: | ---: | ---: | ---: | ---: |")
    for source, cases in workloads(directory):
        images = {}
        for mode, compiler in versions.items():
            image = directory / f"{source.stem}-{mode}"
            subprocess.run(compile_command(compiler, source, mode, image), check=True)
            images[mode] = image
            for name, argv, expected in cases:
                result = subprocess.run([image, *argv], capture_output=True, check=True)
                if result.stdout != expected or result.stderr:
                    raise RuntimeError(f"{mode} produced unexpected output for {name}")
        for name, argv, _ in cases:
            trials[name] = paired(name, [images["before"], *argv], [images["on"], *argv], 40, rng)
        if source == ORIGINAL:
            reference = {mode: path.read_bytes() for mode, path in images.items()}

    trials["Whole CLI"] = paired(
        "Whole CLI", compile_command(args.baseline, ORIGINAL, "before", directory / "before"),
        compile_command(args.candidate, ORIGINAL, "on", directory / "after"), 9, rng)
    for mode, name in [("before", "before"), ("on", "after")]:
        if (directory / name).read_bytes() != reference[mode]:
            raise RuntimeError(f"The timed CLI produced a different {mode} executable")
    for mode, image in reference.items():
        print(f"{mode} executable: {quantity(len(image), SIZES, 4)} ({len(image):,} bytes)")

    probe = directory / "probe"
    subprocess.run([args.sdk / "bin/dart", "compile", "exe", "--packages=.dart_tool/package_config.json",
                    "bench/compiler/linked_step.dart", "-o", probe], cwd=REPO, check=True)
    rows = []
    output = directory / "phase-output"
    for n in range(12):
        for mode in (("off", "on") if n % 2 == 0 else ("on", "off")):
            row = sample_phase([probe, ORIGINAL, mode, output])
            if output.read_bytes() != reference[mode]:
                raise RuntimeError(f"Signed executable differs from the CLI with MIR {mode}")
            rows.append(dict(row, round=n, mode=mode))
    print("| pub/ generation | Elapsed | Observed peak RSS | Growth |"
          "\n| --- | ---: | ---: | ---: |")
    for mode in ("off", "on"):
        group = [row for row in rows if row["mode"] == mode]
        elapsed = median(row["micros"] for row in group)
        peak = median(row["peakRss"] for row in group)
        growth = median(row["peakRss"] - row["startRss"] for row in group)
        print(f"| MIR {mode} | {quantity(elapsed, TIMES, 4)} | {quantity(peak, SIZES, 4)}"
              f" | {quantity(growth, SIZES, 4)} |")
    return {"paired": trials, "generation": rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path, help="self-built parent compiler")
    parser.add_argument("candidate", type=Path, help="self-built candidate compiler")
    parser.add_argument("sdk", type=Path, help="Dart SDK directory")
    parser.add_argument("--raw", type=Path, help="save samples in execution order")
    args = parser.parse_args()
    args.baseline = args.baseline.resolve()
    args.candidate = args.candidate.resolve()
    args.sdk = args.sdk.resolve()
    with tempfile.TemporaryDirectory() as directory:
        rows = measure(args, Path(directory))
    if args.raw:
        args.raw.parent.mkdir(parents=True, exist_ok=True)
        args.raw.write_text(json.dumps(rows, indent=2) + "\n")


if __name__ == "__main__":
    main()
