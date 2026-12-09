import hashlib
import os
import tarfile
import tempfile
import unittest
from pathlib import Path

from release_archive import archive


class ReleaseArchiveTest(unittest.TestCase):
    def test_executable_mtime_does_not_change_the_archive(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            hashes = []
            for mtime in [1000, 2000]:
                directory = root / str(mtime)
                directory.mkdir()
                source = directory / "dartc"
                source.write_bytes(b"executable bytes\n")
                os.utime(source, (mtime, mtime))
                output = directory / "dartc.tar.xz"
                archive(source, output)
                hashes.append(hashlib.sha256(output.read_bytes()).hexdigest())
                with tarfile.open(output) as package:
                    entry, = package
                    self.assertEqual((entry.name, entry.mode, entry.uid, entry.gid, entry.mtime),
                                     ("dartc", 0o755, 0, 0, 0))
                    self.assertEqual(package.extractfile(entry).read(), source.read_bytes())
            self.assertEqual(hashes[0], hashes[1])
