"""Run the bounded inbox model and check which invariant rejects each fault."""

import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
TLC_SHA256 = "28db9aefb82351b746c3d87cfab58a9c82ae704ebcc9ee7544b79e68462d6f1b"


def main(jar):
    if hashlib.sha256(jar.read_bytes()).hexdigest() != TLC_SHA256:
        raise SystemExit("expected the official tla2tools.jar from v1.8.0")
    config = (HERE / "Inbox.cfg").read_text()
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        for name, invariant in (("none", None), ("lockOrder", "Drained"),
                                ("omitRelease", "Ownership"), ("failedWake", "Wake")):
            cfg = work / f"{name}.cfg"
            cfg.write_text(config.replace('"none"', f'"{name}"'))
            run = subprocess.run([
                os.environ.get("JAVA", "java"), "-XX:+UseParallelGC", "-cp", jar, "tlc2.TLC",
                "-workers", "1", "-fp", "0", "-noGenerateSpecTE", "-metadir", work / name,
                "-config", cfg, HERE / "Inbox.tla",
            ], cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            log = run.stdout
            if invariant is None:
                if (run.returncode or "Model checking completed. No error has been found." not in log
                        or "Finished checking temporal properties" not in log):
                    raise SystemExit(log)
                print(re.search(r"\d+ states generated, \d+ distinct states found, 0 states left on queue\.", log)[0])
            else:
                if run.returncode != 12 or f"Invariant {invariant} is violated." not in log:
                    raise SystemExit(log)
                trace = re.findall(r"^State \d+: <(\w+)", log, re.M)
                if name == "omitRelease":
                    replay = ["Register", "Enqueue", "Withdraw", "Drain", "Release"]
                    if [step for step in trace if step in replay] != replay:
                        raise SystemExit("counterexample no longer matches the native replay: " + str(trace))
                print(f"{name}: {invariant} violated after " + " -> ".join(trace))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("jar", type=lambda name: Path(name).resolve())
    main(parser.parse_args().jar)
