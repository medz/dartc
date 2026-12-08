"""Rebuild a leaf CPU profile from the archived samples, without running dartc."""
import argparse
import bisect
import gzip
import hashlib
import json
import struct
from collections import Counter
from pathlib import Path

from profile_groups import selected_groups

OUTSIDE = (1 << 64) - 1


def report(directory):
    meta = json.loads((directory / "profile-meta.json").read_text())

    def verified(name, checksum):
        data = gzip.decompress((directory / name).read_bytes())
        if hashlib.sha256(data).hexdigest() != meta[checksum]:
            raise ValueError(f"wrong SHA-256 for {name}")
        return data

    pcs = verified("pcs.bin.gz", "raw_pc_sha256")
    ranges = verified("sampled-symbols.tsv.gz", "symbol_ranges_sha256")
    if not pcs or len(pcs) != 8 * meta["samples"]:
        raise ValueError("wrong number of CPU samples")
    starts, ends, names = [], [], []
    for row in ranges.decode().splitlines():
        low, high, name = row.split("\t", 2)
        start, end = int(low, 16), (1 << 64) if high == "end" else int(high, 16)
        if not 0 <= start < end <= (1 << 64) or (ends and start < ends[-1]):
            raise ValueError(f"bad symbol range: {row}")
        starts.append(start)
        ends.append(end)
        names.append(name)
    counts = Counter()
    for (ip,) in struct.iter_unpack("<Q", pcs):
        if ip == OUTSIDE:
            name = "[outside compiler executable]"
        else:
            i = bisect.bisect_right(starts, ip) - 1
            if i < 0 or ip >= ends[i]:
                raise ValueError(f"no symbol range for sampled PC {ip:x}")
            name = names[i]
        counts[name] += 1
    return dict(meta, functions=counts.most_common(), selected_families=selected_groups(counts.items()))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="directory containing the profile manifest and .gz files")
    print(json.dumps(report(parser.parse_args().directory), indent=2))
