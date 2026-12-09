"""Write dartc as a single executable with fixed USTAR metadata."""

import hashlib
import json
import re
import struct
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


def identity(image):
    """Read the platform build ID from its load command or named ELF note."""
    def fields(fmt, pos):
        return struct.unpack_from("<" + fmt, image, pos)

    if image[:4] == bytes.fromhex("cffaedfe"):
        cpu, = fields("I", 4)
        count, = fields("I", 16)
        at = 32
        for _ in range(count):
            cmd, size = fields("II", at)
            if cmd == 0x1b and size == 24:
                return {0x100000c: "macos_arm64"}[cpu], image[at + 8:at + 24].hex()
            at += size
    elif image[:6] == b"\x7fELF\x02\x01":
        machine, = fields("H", 18)
        table, = fields("Q", 40)
        stride, count, strings = fields("HHH", 58)
        names, = fields("Q", table + stride * strings + 24)
        for i in range(count):
            at = table + stride * i
            name, kind = fields("II", at)
            if kind == 7 and image.startswith(b".note.gnu.build-id\0", names + name):
                pos, size = fields("QQ", at + 24)
                n, length, note = fields("III", pos)
                if (n, length, note, size) == (4, 16, 3, 32) and image[pos + 12:pos + 16] == b"GNU\0":
                    return {62: "linux_x64", 183: "linux_arm64"}[machine], image[pos + 16:pos + 32].hex()
    raise ValueError("missing dartc image build ID")


def artifact(path, target):
    image = path.read_bytes()
    actual, build_id = identity(image)
    if actual != target:
        raise ValueError(f"{path}: expected {target}, got {actual}")
    return {"file": path.name, "build_id": build_id, "sha256": hashlib.sha256(image).hexdigest()}


def release(executable, library, output):
    target = executable.parent.name
    pubspec = Path(__file__).resolve().parents[1] / "pub/dartc/pubspec.yaml"
    version = re.search(r"^version: (\S+)$", pubspec.read_text(), re.M)[1]
    artifacts = [artifact(path, target) for path in (executable, library)]
    path = output.parent / f"dartc-{target}.json"
    with tempfile.TemporaryDirectory(dir=path.parent) as work:
        package = Path(work) / output.name
        archive(executable, package)
        catalog = {
            "release": version, "target": target, "symbols": "embedded",
            "archive_sha256": hashlib.sha256(package.read_bytes()).hexdigest(), "artifacts": artifacts,
        }
        manifest = Path(work) / path.name
        manifest.write_text(json.dumps(catalog, indent=2) + "\n")
        package.replace(output)
        manifest.replace(path)


if __name__ == "__main__":
    executable, output, *libraries = map(Path, sys.argv[1:])
    if libraries:
        library, = libraries
        release(executable, library, output)
    else:
        archive(executable, output)
