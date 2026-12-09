"""Write dartc as a single executable with fixed USTAR metadata."""

import sys
import tarfile
import tempfile
from pathlib import Path


def archive(executable, output):
    output = Path(output)
    with tempfile.TemporaryDirectory(dir=output.parent) as work, Path(executable).open("rb") as source:
        entry = tarfile.TarInfo("dartc")
        entry.size = source.seek(0, 2)
        source.seek(0)
        entry.mode = 0o755
        entry.mtime = 0
        entry.uid = entry.gid = 0
        staged = Path(work) / output.name
        with tarfile.open(staged, "w:xz", format=tarfile.USTAR_FORMAT) as package:
            package.addfile(entry, source)
        staged.replace(output)


if __name__ == "__main__":
    archive(*sys.argv[1:])
