"""Run the packaged compiler and library on their target and identify failures."""

import argparse
import ctypes
import hashlib
import json
import os
import platform
import re
import shutil
import signal
import subprocess
import tarfile
import tempfile
from pathlib import Path

from release_archive import artifact


def installed_symbols(path, build_id):
    if platform.system() == "Darwin":
        output = subprocess.check_output(["dwarfdump", "--uuid", path], text=True)
        identifier = re.search(r"UUID: ([\da-f-]+)", output, re.I)[1].replace("-", "").lower()
    else:
        output = subprocess.check_output(["readelf", "-n", path], text=True)
        identifier = re.search(r"Build ID: ([\da-f]+)", output)[1]
    symbols = subprocess.check_output(["nm", "-n", path], text=True)
    names = re.findall(r"^[\da-f]+ [tT] dart\.\d+\.", symbols, re.M)
    if identifier != build_id or not names:
        raise ValueError(f"{path.name}: native tools could not confirm its ID and Dart function names")
    return len(names)


def compile_failure(library, source, output):
    args = json.dumps({"command": "cli", "arguments": [str(source), "-o", str(output)]}).encode()
    invoke = ctypes.CDLL(str(library)).dartc_invoke
    invoke.argtypes = [ctypes.c_char_p, ctypes.c_ssize_t, ctypes.POINTER(ctypes.c_size_t)]
    invoke.restype = None
    out = (ctypes.c_size_t * 4)()
    invoke(args, len(args), out)
    free = ctypes.CDLL(None).free
    free.argtypes = [ctypes.c_void_p]
    free.restype = None
    try:
        reply = json.loads(ctypes.string_at(out[0], out[1]))
    finally:
        free(out[0])
        free(out[2])
    if reply["exitCode"] != 1 or ":1:16:" not in reply["stderr"] or output.exists():
        raise ValueError(f"expected a positioned compile failure: {reply}")
    return reply["exitCode"]


def symbolize_signal(program, work, env):
    debugger = subprocess.run([
        "lldb", "--batch", "-o", "settings set target.disable-aslr false", "-o", "run signal",
        "-k", "thread backtrace", "-k", "image list -o -f probe", str(program),
    ], cwd=work, env=env, capture_output=True, text=True, check=True).stdout
    frame = re.search(r"frame #\d+: (0x[\da-f]+) probe`[^\n]*?\.deliberateSignal\b", debugger)
    slide = re.search(r"\[\s*0\]\s+(0x[\da-f]+) [^\n]*/probe", debugger)
    if "signal SIGABRT" not in debugger or not frame or not slide:
        raise ValueError(debugger)
    address = int(frame[1], 16) - int(slide[1], 16)
    symbols = subprocess.check_output(["nm", "-n", program], text=True)
    start, name = max((int(at, 16), symbol) for at, symbol in
                      re.findall(r"^([\da-f]+) [tT] (.+)$", symbols, re.M) if int(at, 16) <= address)
    if not name.endswith(".deliberateSignal"):
        raise ValueError(f"PC {address:#x} resolved to {name}")
    return {"function": name, "file_address": hex(address), "offset": address - start}


def smoke(catalog, library, fixture, work, debug):
    record = json.loads(catalog.read_text())
    target = {"Darwin": "macos", "Linux": "linux"}[platform.system()] + "_" + {
        "arm64": "arm64", "aarch64": "arm64", "x86_64": "x64"
    }[platform.machine()]
    archive = catalog.parent / f"dartc-{target}.tar.xz"
    if record["target"] != target or hashlib.sha256(archive.read_bytes()).hexdigest() != record["archive_sha256"]:
        raise ValueError(f"archive and {catalog} do not match this host")
    compiler = work / "dartc"
    with tarfile.open(archive) as package:
        with package.extractfile("dartc") as entry, compiler.open("wb") as dest:
            shutil.copyfileobj(entry, dest)
    compiler.chmod(0o755)
    if [artifact(path, target) for path in (compiler, library)] != record["artifacts"]:
        raise ValueError("release build ID or artifact hash mismatch")
    names = {path.name: installed_symbols(path, item["build_id"]) for path, item in
             zip((compiler, library), record["artifacts"])}
    env = {"PATH": os.environ["PATH"], "HOME": str(work), "TMPDIR": str(work)}
    source = work / "main.dart"
    shutil.copyfile(fixture, source)
    program = work / "probe"
    subprocess.run([compiler, source, "--symbols", "-o", program], cwd=work, env=env, check=True)
    image = artifact(program, target)
    results = {}
    for action in ("normal", "error", "signal"):
        args = [] if action == "normal" else [action]
        run = subprocess.run([program, *args], cwd=work, env=env, capture_output=True, text=True)
        expected = {"normal": 0, "error": 255, "signal": -signal.SIGABRT}[action]
        if run.returncode != expected or run.stdout.strip() != image["build_id"]:
            raise ValueError(f"{action}: {run.returncode}, {run.stdout!r}, {run.stderr!r}")
        results[action] = {"exit": run.returncode}
        if action == "error":
            frame = re.search(r"^#0\s+(deliberateError) \(.*main\.dart:(\d+)\)", run.stderr, re.M)
            if not frame or "release smoke" not in run.stderr:
                raise ValueError(run.stderr)
            results[action].update(function=frame[1], line=int(frame[2]))
    source.write_text("void main() => missing();\n")
    results["compile_failure"] = {"exit": compile_failure(library, source, work / "invalid")}
    if debug:
        results["signal"].update(symbolize_signal(program, work, env))
    return {"release": record["release"], "target": target, "artifacts": record["artifacts"],
            "named_functions": names, "program": image, "outcomes": results}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("library", type=Path)
    parser.add_argument("--debug-signal", action="store_true", help="capture and symbolize the macOS caller PC")
    args = parser.parse_args()
    probe = Path(__file__).resolve().parents[1] / "test/driver/build_identity.dart"
    with tempfile.TemporaryDirectory() as root:
        print(json.dumps(smoke(args.catalog.resolve(), args.library.resolve(), probe,
                               Path(root).resolve(), args.debug_signal), indent=2))
