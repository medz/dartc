"""Measure the compiler build, then invoke the resulting Linux x64 compilers."""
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
from urllib.parse import unquote, urljoin, urlsplit

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
REVISIONS = {
    "release": "7eaa33a7fc0933bc292434f4c25b9af5a84db653",
    "main": "936ec5048f7e082a40f2eb10aa2d7ee2303c4b40",
}
TARGET = "--target=linux-x64"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def output(args, cwd=None):
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def prepare(directory, rev):
    subprocess.run(["git", "clone", "--quiet", "--no-checkout", ROOT, directory], check=True)
    subprocess.run(["git", "checkout", "--quiet", "--detach", rev], cwd=directory, check=True)
    shutil.copyfile(HERE / "dependencies.lock", directory / "pubspec.lock")
    for cmd in (["dart", "pub", "get", "--enforce-lockfile"],
                ["dart", "run", "patchwork", "apply", "analyzer"]):
        subprocess.run(cmd, cwd=directory, check=True)


def check_analyzer(directory):
    config = directory / ".dart_tool/package_config.json"
    root = config.parent / "patchwork/analyzer@14.7.0"
    package, = (p for p in json.loads(config.read_text())["packages"] if p["name"] == "analyzer")
    uri = urlsplit(urljoin(config.as_uri(), package["rootUri"]))
    if (uri.scheme != "file" or uri.netloc not in ("", "localhost") or uri.query or uri.fragment
            or Path(unquote(uri.path)) != root or package.get("packageUri") != "lib/"
            or package.get("languageVersion") != "3.13"):
        raise ValueError(f"wrong analyzer resolution in {config}")

    tree = hashlib.sha256()
    for path in sorted(root.rglob("*"), key=os.fspath):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise ValueError(f"unexpected entry in patched analyzer: {path}")
        name = path.relative_to(root).as_posix()
        if path.is_file() and name != ".patchwork/applied.json":
            tree.update(name.encode() + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    if tree.hexdigest() != PATCHED_ANALYZER:
        raise ValueError(f"wrong patched analyzer in {root}")


def measured(work, raw, tag, argv, cwd, artifact, **extra):
    log = work / (tag + ".log")
    with log.open("xb") as stream:
        start = time.monotonic_ns()
        child = subprocess.Popen(argv, cwd=cwd, stdout=stream, stderr=subprocess.STDOUT)
        _, status, usage = os.wait4(child.pid, 0)
        end = time.monotonic_ns()
        child.returncode = os.waitstatus_to_exitcode(status)
    row = dict(tag=tag, argv=list(map(str, argv)), cwd=str(cwd),
               elapsed_ns=end - start, peak_rss_kib=usage.ru_maxrss,
               user_seconds=usage.ru_utime, system_seconds=usage.ru_stime,
               exit=child.returncode, **extra)
    if child.returncode == 0:
        row.update(bytes=artifact.stat().st_size, sha256=digest(artifact))
    record(raw, row)
    if child.returncode:
        raise RuntimeError(f"{tag} failed; see {log}")
    return row["sha256"]


def record(raw, row):
    raw.write(json.dumps(row) + "\n")
    raw.flush()
    os.fsync(raw.fileno())


def validate(artifact, workload, hello, cwd, probe):
    if workload == "self":
        probe.unlink(missing_ok=True)
        subprocess.run([artifact, hello, TARGET, "-o", probe], cwd=cwd, check=True)
        artifact = probe
    result = subprocess.check_output([artifact], cwd=cwd)
    if result != b"hello\n":
        raise ValueError(f"incorrect hello output: {result!r}")
    return hashlib.sha256(result).hexdigest()


def run(args):
    work = args.work.resolve()
    work.mkdir(parents=True, exist_ok=False)
    checkout = {}
    inputs = (args.release_tree, args.main_tree)
    for (label, rev), source in zip(REVISIONS.items(), inputs):
        directory = source.resolve() if source else work / label
        if not source:
            prepare(directory, rev)
        if output(["git", "rev-parse", "HEAD"], directory) != rev:
            raise ValueError(f"wrong source revision in {directory}")
        subprocess.run(["git", "diff", "--quiet", "HEAD", "--"], cwd=directory, check=True)
        if digest(directory / "pubspec.lock") != PATCHED_LOCK:
            raise ValueError(f"wrong resolved dependencies in {directory}")
        check_analyzer(directory)
        checkout[label] = directory
    fixed = checkout["main"]
    hello = fixed / "test/programs/program/hello.dart"
    entry = fixed / ".dart_tool/dartc/main.dart"
    compilers = {label: work / (label + "-dartc") for label in checkout}
    sdk = Path(shutil.which("dart")).resolve()
    meta = dict(revisions=REVISIONS, target="linux-x64", sdk=output([sdk, "--version"]),
                sdk_revision=(sdk.parents[1] / "revision").read_text().strip(),
                sdk_sha256=digest(sdk), dependency_lock=PATCHED_LOCK, analyzer_sha256=PATCHED_ANALYZER,
                cpu=next(s.split(":", 1)[1].strip() for s in
                         Path("/proc/cpuinfo").read_text().splitlines() if s.startswith("model name")),
                host=platform.platform(), cpu_affinity=sorted(os.sched_getaffinity(0)),
                rounds=args.rounds, hello_sha256=digest(hello))
    if "version: 3.14.0 " not in meta["sdk"] or meta["sdk_revision"] != SDK_REVISION:
        raise ValueError("use the official Dart 3.14.0 linux-x64 SDK")
    with (work / "samples.jsonl").open("x") as raw:
        record(raw, dict(type="host", **meta))
        for label, directory in checkout.items():
            measured(work, raw, "build-" + label,
                     [sdk, "run", "tool/build.dart", compilers[label]],
                     directory, compilers[label], phase="build", compiler=label)
        record(raw, dict(type="inputs", self_sha256=digest(entry),
                         bytes=entry.stat().st_size, package_config=str(fixed / ".dart_tool/package_config.json")))
        known = {}
        for rnd in range(args.rounds):
            order = ("release", "main") if rnd % 2 == 0 else ("main", "release")
            for workload, program in (("hello", hello), ("self", entry)):
                for label in order:
                    tag = f"{workload}-{rnd + 1}-{label}"
                    artifact = work / "product"
                    artifact.unlink(missing_ok=True)
                    sha = measured(work, raw, tag, [compilers[label], program, TARGET, "-o", artifact],
                                   fixed, artifact, phase=workload, compiler=label, round=rnd + 1)
                    if sha != known.setdefault((workload, label), sha):
                        raise ValueError(f"output changed across repetitions: {tag}")
                    checked = validate(artifact, workload, hello, fixed, work / "verification-hello")
                    record(raw, dict(type="validation", tag=tag, stdout_sha256=checked))
    if args.profile:
        subprocess.run(["python3", "-B", HERE / "profile.py", work, fixed], check=True)


PATCHED_LOCK = "c87a7f4abfdf844e933bf7f839c668d1fcd2104838926e2d32d6adafe649c26d"
PATCHED_ANALYZER = "20fe57dda36a36b0febf61442596c291aeed0d0d3f2cd5a99410bf09f7cbc6df"
SDK_REVISION = "fa8c1270c374c1346931583a17c3b7f278d3822d"

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path, help="new directory for checkouts, logs and raw samples")
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--profile", action="store_true", help="sample a separate fixed self compile")
    parser.add_argument("--release-tree", type=Path, help="use a prepared checkout of v0.6.1")
    parser.add_argument("--main-tree", type=Path, help="use a prepared checkout of the pinned main")
    args = parser.parse_args()
    if args.rounds < 1 or platform.system() != "Linux" or platform.machine() != "x86_64":
        parser.error("requires Linux x64 and at least one round")
    # A runner's benchmark directories share this advisory lock.
    args.work.resolve().parent.mkdir(parents=True, exist_ok=True)
    with (args.work.resolve().parent / "timing.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        run(args)
