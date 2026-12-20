"""Use the existing wait4 clock. Change only the program doing the build."""
from hashlib import sha256
from pathlib import Path
from subprocess import check_output, run
import json
import os
import platform
import re
import shutil

results = Path("build/results")
entry = (results / "build.txt").read_text().splitlines()[0].split()[-1]
assert entry == (results / "current.txt").read_text().splitlines()[0].split()[-1]
common = [entry, "--symbols", "--report-backend"]
mac = platform.system() == "Darwin"
arch = {"arm64": "arm64", "aarch64": "arm64", "x86_64": "x64"}[platform.machine()]
host = ("macos-" if mac else "linux-") + arch
library = "DYLD_INSERT_LIBRARIES" if mac else "LD_PRELOAD"
probe = str(Path("build/observe").resolve())
reports = (results / "builds.jsonl").open("w", buffering=1)


def digest(binary):
    return sha256(Path(binary).read_bytes()).hexdigest()


def sample(kind, arm, index, args, output=None, env=None):
    command = ["build/clock", *args]
    process = run(command, capture_output=True, text=True, env={**os.environ, **(env or {})})
    log, _, stamp = process.stderr.rpartition("\ndartc-time ")
    row = dict(kind=kind, arm=arm, index=index, command=command, environment=env,
               code=process.returncode, stdout=process.stdout, stderr=log, load=os.getloadavg())
    if stamp:
        row.update(zip(["ns", "rss", "user_us", "system_us", "minor_faults"], map(int, stamp.split())))
    if output and Path(output).exists():
        row.update(sha256=digest(output), size=Path(output).stat().st_size)
    print(json.dumps(row), file=reports)
    print(kind, arm, index, process.returncode, stamp.strip(), row.get("sha256"), process.stdout.splitlines()[:1], log[:250])
    if kind == "strict" and process.returncode == 1:
        assert "Not supported yet:" in log and "sha256" not in row
        return row
    process.check_returncode()
    assert row["ns"] > 0
    if output:
        assert row["stdout"].splitlines()[0] == "backend=mixed target=" + host
        assert row["size"] > 0
    return row


sample("strict", "bootstrap", 0, ["build/dartc", *common, "--only-ssa", "-o", "build/strict"], "build/strict")
policies = {"serial": "0", "auto": "auto", "fixed": "1,none"}
binaries = {name: "build/" + name for name in [*policies, "control"]}
for name, policy in policies.items():
    binary = binaries[name]
    sample("prepare", name, 0, ["build/dartc", *common, "--parallel=" + policy, "-o", binary], binary)
    image = check_output(["file", "-b", binary], text=True)
    print(image)
    assert ("Mach-O" if mac else "ELF") in image
    assert ("arm64" if mac else "aarch64" if arch == "arm64" else "x86-64") in image
    report = check_output(["size", "-m" if mac else "-A", binary], text=True)
    (results / (name + ".sections")).write_text(report)
shutil.copy(binaries["serial"], binaries["control"])
assert digest(binaries["control"]) == digest(binaries["serial"])
expected = digest(binaries["auto"])
emission = [*common, "--parallel=auto", "-o", "build/rebuilt"]

# Rotate positions and alternate order, including a copy of the serial compiler.
order = ["serial", "auto", "fixed", "control"]
help_text = check_output(["build/dartc", "--help"], text=True)
for kind in ["startup", "self"]:
    for i in range(12):
        cycle = order[i // 2 % 4:] + order[:i // 2 % 4]
        for name in cycle if i % 2 == 0 else reversed(cycle):
            if kind == "startup":
                row = sample(kind, name, i, [binaries[name], "--help"])
                assert row["stdout"] == help_text
            else:
                row = sample(kind, name, i, [binaries[name], *emission], "build/rebuilt")
                assert row["sha256"] == expected

# Observe generated workers separately. Ignore unrelated runtime threads.
for name in ["auto", "fixed", "serial"]:
    binary = binaries[name]
    symbols = check_output(["nm", binary], text=True)
    matches = re.findall(r"^([0-9a-fA-F]+) \w dartc:runtime\.worker$", symbols, re.M)
    if not matches:
        assert name == "serial"
        print("No generated worker symbol in serial compiler")
        continue
    assert len(matches) == 1
    offset = int(matches[0], 16) - (0x100000000 if mac else 0)
    observed = sample("probe", name, 0, [binary, *emission], "build/rebuilt",
                      {library: probe, "PROBE_ENTRY": format(offset, "x")})
    assert observed["sha256"] == expected
    joins = observed["stderr"].count("joined ")
    print(name, "generated joins", joins)
    if name == "fixed":
        assert joins > 0
    if name == "serial":
        assert joins == 0
