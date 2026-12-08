"""Summarize complete Fama Linux x64 sample files, weighting each round equally."""
import json
import sys
from pathlib import Path
from statistics import median


def report(path):
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    config, = [r for r in rows if r["type"] == "host"]
    for build in (r for r in rows if r["type"] == "build"):
        label = build["compiler"]
        matching = [r for r in rows if r.get("compiler") == label]
        parity, = [r for r in matching if r["type"] == "parity"]
        assert parity["single"] == 1 and parity["batch_slots"] == config["count"]
        cold = [r for r in matching if r["type"] == "cold"]
        batch = [r for r in matching if r["type"] == "batch"]
        rounds = set(range(1, config["rounds"] + 1))
        for group in (cold, batch):
            assert len(group) == len(rounds) and {r["round"] for r in group} == rounds
        rates, warm, final, retained = [], [], [], []
        for row in batch:
            calls = row["calls"]
            assert row["warmup"] == config["warmup"]
            timed = calls[row["warmup"]:]
            assert len(timed) == config["batches"]
            rates.append(1e9 * config["count"] * len(timed) / sum(c["call_ns"] for c in timed))
            warm.append(calls[row["warmup"] - 1]["after_drop_rss_kib"])
            final.append(timed[-1]["after_drop_rss_kib"])
            retained.extend(c["after_drop_rss_kib"] for c in timed)
        print(label)
        print(f"  cold launch to ready, median ms: {median(r['to_ready_ns'] for r in cold) / 1e6:.3f}")
        print(f"  first single call, median ms: {median(r['calls'][0]['call_ns'] for r in cold) / 1e6:.3f}")
        print(f"  files/s, round median (range): {median(rates):.2f} ({min(rates):.2f}–{max(rates):.2f})")
        for name, values in [("batch ready", [r["ready_rss_kib"] for r in batch]),
                             ("after warmup", warm), ("after final batch", final)]:
            print(f"  {name}, median RSS MiB: {median(values) / 1024:.2f}")
        print(f"  timed post-drop RSS range MiB: {min(retained) / 1024:.2f}–{max(retained) / 1024:.2f}")
        print(f"  linked increment, bytes: {build['linked_increment_bytes']:,}")


if __name__ == "__main__":
    report(Path(sys.argv[1]))
