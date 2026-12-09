"""Resolve the pinned Dart workspace and verify the patched analyzer."""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

SDK_VERSION = "3.14.0"
SDK_REVISION = "fa8c1270c374c1346931583a17c3b7f278d3822d"
PATCHED_LOCK = "c87a7f4abfdf844e933bf7f839c668d1fcd2104838926e2d32d6adafe649c26d"
PATCHED_ANALYZER = "20fe57dda36a36b0febf61442596c291aeed0d0d3f2cd5a99410bf09f7cbc6df"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_analyzer(directory, expected):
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
    if tree.hexdigest() != expected:
        raise ValueError(f"wrong patched analyzer in {root}")


def prepare(offline):
    dart = Path(shutil.which("dart")).resolve()
    sdk = dart.parents[1]
    if ((sdk / "version").read_text().strip() != SDK_VERSION
            or (sdk / "revision").read_text().strip() != SDK_REVISION):
        raise ValueError(f"expected Dart {SDK_VERSION} at revision {SDK_REVISION}")

    directory = Path.cwd()
    if (directory / "pubspec_overrides.yaml").exists():
        raise ValueError("CI preparation requires a clean workspace without pubspec_overrides.yaml")
    lock = directory / "pubspec.lock"
    shutil.copyfile(Path(__file__).with_name("ci-dependencies.lock"), lock)
    resolve = [dart, "pub", "get", *(["--offline"] if offline else [])]
    subprocess.run([*resolve, "--enforce-lockfile"], check=True)
    subprocess.run([dart, "run", "patchwork", "apply", "analyzer", "--no-pub-get"], check=True)
    subprocess.run(resolve, check=True)
    if digest(lock) != PATCHED_LOCK:
        raise ValueError(f"wrong dependencies after analyzer patch in {lock}")
    check_analyzer(directory, PATCHED_ANALYZER)
    print(f"Dart {SDK_VERSION} ({SDK_REVISION})")
    print(f"Resolved lock SHA-256 {PATCHED_LOCK}")
    print(f"Patched analyzer SHA-256 {PATCHED_ANALYZER}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline", action="store_true", help="use existing Pub cache")
    prepare(parser.parse_args().offline)
