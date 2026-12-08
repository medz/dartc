"""Build Fama's real Rust formatter in a disposable checkout and compare bytes."""
import argparse
import fcntl
import hashlib
import json
import os
import platform
import shutil
import subprocess
import time
from pathlib import Path
from urllib.parse import unquote, urljoin, urlparse

HERE = Path(__file__).resolve().parent
FAMA = "6d9b0790d9f562bb37a0e7694fa891eb7db2591f"
SDK = "fa8c1270c374c1346931583a17c3b7f278d3822d"
RUST = "20ddd01716a87c0fcf06ae4752d85a4abc15bcdf"
COUNT = 64


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def command(args, cwd=None, **opts):
    subprocess.run(args, cwd=cwd, check=True, **opts)


def version(*args):
    return subprocess.check_output(args, text=True).strip()


def corpus(work, native):
    config = native / ".dart_tool/package_config.json"
    pkg = next(p for p in json.loads(config.read_text())["packages"] if p["name"] == "dart_style")
    package = Path(unquote(urlparse(urljoin(config.as_uri(), pkg["rootUri"])).path))
    files = sorted((package / "lib").rglob("*.dart"))[:COUNT]
    if len(files) != COUNT:
        raise ValueError("incomplete dart_style corpus")
    inputs, expected = work / "input", work / "expected"
    inputs.mkdir()
    manifest = []
    for i, source in enumerate(files):
        filename = f"{i:02}.dart"
        dest = inputs / filename
        # Half the real library files have a leading blank line to format away.
        dest.write_bytes((b"\n" if i % 2 else b"") + source.read_bytes())
        manifest.append(dict(slot=i, path=str(source.relative_to(package)), source=sha(source), input=sha(dest)))
    command(["dart", f"--packages={config}", HERE / "reference.dart", inputs, expected])
    for row in manifest:
        row["expected"] = sha(expected / f"{row['slot']:02}.dart")
    (work / "corpus.json").write_text(json.dumps(manifest, indent=2) + "\n")


def build_host(repo, work, label, control=False):
    env = os.environ.copy()
    env.pop("FAMA_LINK_CONTROL", None)
    if control:
        env["FAMA_LINK_CONTROL"] = "1"
    command(["cargo", "build", "--release", "--locked", "--target", "x86_64-unknown-linux-gnu",
             "-p", "fama-dart", "--example", "dartc_bench"], repo, env=env)
    host = work / label
    shutil.copy2(repo / "target/x86_64-unknown-linux-gnu/release/examples/dartc_bench", host)
    if ".symtab" in version("readelf", "-SW", str(host)):
        raise ValueError(f"expected a stripped release build: {host}")
    return host


def observe(host, work, mode, runs):
    launch = time.perf_counter_ns()
    with subprocess.Popen([host, work, mode, str(runs)], stdout=subprocess.PIPE, text=True) as child:
        ready = child.stdout.readline().split()
        ready_ns = time.perf_counter_ns() - launch
        if not ready or ready[0] != "ready":
            raise RuntimeError(f"host exited before readiness: {host}")
        samples = []
        for line in child.stdout:
            kind, elapsed, rss = line.split()
            if kind != "sample":
                raise ValueError(line)
            samples.append(dict(call_ns=int(elapsed), after_drop_rss_kib=int(rss)))
        if child.wait() or len(samples) != runs:
            raise RuntimeError(f"host failed its per-slot SDK byte check: {host}, {mode}")
    return dict(to_ready_ns=ready_ns, ready_rss_kib=int(ready[1]), calls=samples)


def run(args):
    work = args.work.resolve()
    work.mkdir(parents=True, exist_ok=False)
    repo = work / "fama"
    command(["git", "clone", "--quiet", "--no-checkout", args.fama_source, repo])
    command(["git", "checkout", "--quiet", "--detach", FAMA], repo)
    # Cargo reads path dependencies of every member when it opens the upstream workspace.
    command(["git", "submodule", "update", "--init", "--depth", "1", "formatters/ruby/rubyfmt"], repo)
    formatter = repo / "formatters/dart"
    native = formatter / "native-src"
    command(["dart", "pub", "get", "--enforce-lockfile"], native)
    corpus(work, native)
    example = formatter / "examples/dartc_bench.rs"
    example.parent.mkdir(exist_ok=True)
    shutil.copyfile(HERE / "host.rs", example)

    raw = work / "samples.jsonl"
    def record(**fields):
        with raw.open("a") as f:
            f.write(json.dumps(fields) + "\n")
            f.flush()
            os.fsync(f.fileno())

    cpu = next(s.split(":", 1)[1].strip() for s in Path("/proc/cpuinfo").read_text().splitlines()
               if s.startswith("model name"))
    record(type="host", cpu=cpu, os=platform.platform(), affinity=sorted(os.sched_getaffinity(0)),
           target="linux-x64", workers=args.workers, sdk=version("dart", "--version"),
           rust=version("rustc", "-Vv"), cargo=version("cargo", "--version"), fama=FAMA,
           pub_lock=sha(native / "pubspec.lock"), cargo_lock=sha(repo / "Cargo.lock"),
           corpus_manifest=sha(work / "corpus.json"), count=COUNT, rounds=args.rounds,
           batches=args.batches, warmup=args.warmup, line_width=80, line_ending="LF")
    compilers = {"0.6.0": ["dart", "run", "dartc"]}
    if args.candidate:
        if sha(args.candidate) != args.candidate_sha256:
            raise ValueError("candidate compiler SHA-256 differs from the supplied build")
        compilers[args.candidate_revision] = [str(args.candidate.resolve())]
    hosts = {}
    archive = formatter / "native/libdartfmt-linux_x64.a.zst"
    for label, compiler in compilers.items():
        lib = work / f"formatter-{label}.a"
        header = work / f"formatter-{label}.h"
        command([*compiler, "lib/dartfmt.dart", "--kind", "static", "--target", "linux-x64",
                 "--header", header, "-o", lib], native)
        symbols = version("nm", "-g", "--defined-only", str(lib))
        for symbol in ["fama_dart_format", "fama_dart_format_batch"]:
            if not any(line.split()[-2:] == ["T", symbol] for line in symbols.splitlines()):
                raise ValueError(f"missing export {symbol}")
        command(["zstd", "-q", "-19", "-f", lib, "-o", archive])
        if not hosts:
            control = build_host(repo, work, "control", True)
            observe(control, work, "batch", 1)
        host = hosts[label] = build_host(repo, work, "host-" + label)
        record(type="build", compiler=label, compiler_binary=args.candidate_sha256 if label != "0.6.0" else
               sha(next((Path(os.environ["PUB_CACHE"]) / "hosted/pub.dev/dartc-0.6.0/native/linux_x64").glob("libdartc.so"))),
               archive_bytes=lib.stat().st_size, archive_sha256=sha(lib), header=sha(header),
               compressed_bytes=archive.stat().st_size, host_bytes=host.stat().st_size, host_sha256=sha(host),
               control_bytes=control.stat().st_size, control_sha256=sha(control),
               linked_increment_bytes=host.stat().st_size - control.stat().st_size)
        # An unpopulated slot or one differing byte aborts before collecting timings.
        observe(host, work, "single", 1)
        observe(host, work, "batch", 1)
        record(type="parity", compiler=label, single=1, batch_slots=COUNT)
    for rnd in range(args.rounds):
        order = list(hosts) if rnd % 2 == 0 else list(reversed(hosts))
        for label in order:
            record(type="cold", compiler=label, round=rnd + 1, **observe(hosts[label], work, "single", 1))
        for label in order:
            obs = observe(hosts[label], work, "batch", args.warmup + args.batches)
            record(type="batch", compiler=label, round=rnd + 1, warmup=args.warmup, **obs)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path, help="a new directory for the checkout, SDK output and raw samples")
    parser.add_argument("--fama-source", default="https://github.com/AkaraChen/fama.git")
    parser.add_argument("--workers", type=int, default=9, help="required min(online CPUs, 64)")
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--batches", type=int, default=20)
    parser.add_argument("--warmup", type=int, default=2)
    parser.add_argument("--candidate", type=Path, help="compiled dartc binary to compare with pinned 0.6.0")
    parser.add_argument("--candidate-revision")
    parser.add_argument("--candidate-sha256")
    args = parser.parse_args()
    sdk = Path(shutil.which("dart")).resolve().parents[1]
    if (platform.system(), platform.machine()) != ("Linux", "x86_64"):
        parser.error("the target and RSS sampler require Linux x64")
    if (sdk / "revision").read_text().strip() != SDK or RUST not in version("rustc", "-Vv"):
        parser.error("requires Dart SDK 3.14.0 and rustc 1.100.1 on PATH")
    if min(os.sysconf("SC_NPROCESSORS_ONLN"), COUNT) != args.workers:
        parser.error("host online CPU count does not produce the requested Fama worker count")
    if min(args.rounds, args.batches, args.warmup) < 1:
        parser.error("rounds, batches and warmup must be positive")
    if args.candidate and (not args.candidate_revision or len(args.candidate_revision) != 40 or
                           any(c not in "0123456789abcdef" for c in args.candidate_revision) or not args.candidate_sha256):
        parser.error("supply the candidate's full Git SHA and its binary SHA-256")
    os.environ["PUB_CACHE"] = str(args.work.resolve() / "pub-cache") if "PUB_CACHE" not in os.environ else os.environ["PUB_CACHE"]
    args.work.resolve().parent.mkdir(parents=True, exist_ok=True)
    with (args.work.resolve().parent / "timing.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        run(args)
