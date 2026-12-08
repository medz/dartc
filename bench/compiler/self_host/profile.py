"""Sample one additional compiled-compiler run; keep it out of the timing series."""
import bisect
import collections
import gzip
import hashlib
import json
import os
import struct
import subprocess
import sys
from pathlib import Path

from measure import HERE, TARGET, digest, validate
from profile_groups import selected_groups


def profile(work, fixed):
    entry = fixed / ".dart_tool/dartc/main.dart"
    compiler = work / "profile-dartc"
    subprocess.run(["dart", entry, entry, TARGET, "--symbols", "-o", compiler], cwd=fixed, check=True)
    hashes = []
    for index, exe in enumerate((compiler, work / "main-dartc")):
        text = work / f"text-{index}.bin"
        subprocess.run(["objcopy", f"--dump-section=.text={text}", exe, work / "inspect.elf"], check=True)
        hashes.append(digest(text))
    if hashes[0] != hashes[1]:
        raise ValueError("the symbolized compiler has different .text from the measured compiler")
    sampler = work / "sample.so"
    subprocess.run(["cc", "-O2", "-Wall", "-Werror", "-shared", "-fPIC", HERE / "sample.c",
                    "-ldl", "-o", sampler], check=True)
    raw, artifact = work / "pcs.bin", work / "profile-product"
    subprocess.run([compiler, entry, TARGET, "-o", artifact], cwd=fixed, check=True,
                   env={**os.environ, "LD_PRELOAD": str(sampler), "DARTC_PROFILE_PCS": str(raw)})
    output_sha = digest(artifact)
    rows = [json.loads(line) for line in (work / "samples.jsonl").read_text().splitlines()]
    if not any(r.get("phase") == "self" and r.get("compiler") == "main" and r["sha256"] == output_sha for r in rows):
        raise ValueError("profile produced different compiler output")
    stdout = validate(artifact, "self", fixed / "test/programs/program/hello.dart", fixed, work / "profile-hello")
    symbols = []
    for line in subprocess.check_output(["nm", "-n", "--defined-only", compiler], text=True).splitlines():
        fields = line.split(maxsplit=2)
        if len(fields) == 3 and fields[1] in ("t", "T"):
            symbols.append((int(fields[0], 16), fields[2]))
    addresses = [a for a, _ in symbols]
    counts = collections.Counter()
    used = set()
    pcs = raw.read_bytes()
    if not pcs or not symbols:
        raise RuntimeError("no CPU samples or named functions")
    for (ip,) in struct.iter_unpack("<Q", pcs):
        index = bisect.bisect_right(addresses, ip) - 1
        if ip == 2 ** 64 - 1:
            name = "[outside compiler executable]"
        else:
            name = symbols[index][1] if index >= 0 else "[before first symbol]"
            if index >= 0:
                used.add(index)
        counts[name] += 1
    ranges = "".join(
        f"{addresses[i]:x}\t{addresses[i + 1]:x}\t{symbols[i][1]}\n" if i + 1 < len(addresses)
        else f"{addresses[i]:x}\tend\t{symbols[i][1]}\n" for i in sorted(used))
    (work / "sampled-symbols.tsv.gz").write_bytes(gzip.compress(ranges.encode(), mtime=0))
    (work / "pcs.bin.gz").write_bytes(gzip.compress(pcs, mtime=0))
    report = dict(interval_cpu_us=10000, samples=sum(counts.values()), text_sha256=hashes[0],
                  symbolized_compiler_sha256=digest(compiler), profile_output_sha256=output_sha,
                  hello_stdout_sha256=stdout, raw_pc_sha256=hashlib.sha256(pcs).hexdigest(),
                  functions=counts.most_common(), selected_families=selected_groups(counts.items()))
    (work / "profile.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    profile(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
