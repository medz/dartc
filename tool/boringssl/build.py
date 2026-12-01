"""Rebuild one pinned TLS asset on its target operating system."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import urllib.request

from pack import Image
from elf import read_elf
from macho import read_macho

HERE = Path(__file__).resolve().parent
SDK = HERE.parent.parent / "src/sdk/native/io/boringSslTls"
REVISION = "c7eb007fd10627f1abb41a3e368b85e24cd20af9"
ARCHIVE_SHA = "d6d58367bd547975fdf97cb03e88e1169421d39cc6d1763613c0667c4f033fd2"
GCC_SHA = "4a079125094bfdd95084eaa5a5a03fbb665bd4d2fde07ed4e0ba959ddf46ca79"
GCC_SOURCE = ("https://raw.githubusercontent.com/gcc-mirror/gcc/releases/"
              "gcc-12.2.0/libstdc%2B%2B-v3/src/c%2B%2B11/functexcept.cc")


def checked(path, folder, name, url, sha):
    if path is None:
        path = folder / name
        urllib.request.urlretrieve(url, path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != sha:
        raise ValueError(f"Unexpected digest of {path}")
    return path


class Toolchain:
    def __init__(self, container):
        self.command = ["docker", "exec", "-i", container] if container else []

    def run(self, args, **options):
        return subprocess.run([*self.command, *args], check=True, **options)

    def output(self, args):
        return self.run(args, stdout=subprocess.PIPE, text=True).stdout.strip()


def target_name(tools):
    system, arch = tools.output(["uname", "-sm"]).split()
    return {("Darwin", "arm64"): "macos_arm64", ("Linux", "aarch64"): "linux_arm64",
            ("Linux", "x86_64"): "linux_x64"}[(system, arch)]


def make_objects(source, out, target, jobs, tools):
    manifest = json.loads((source / "gen/sources.json").read_text())
    mac = target == "macos_arm64"
    files = []
    for collection in ("bcm", "crypto", "ssl"):
        group = manifest[collection]
        files.extend(source / name for name in group["srcs"])
        files.extend(source / name for name in group.get("asm", [])
                     if "win." not in name and ("linux." if mac else "apple.") not in name)
    files.append(Path(shutil.copy(HERE / "symbols.c", out)))
    flags = ["-I" + str(source / "include"), "-DOPENSSL_SMALL", "-DBORINGSSL_IMPLEMENTATION",
             "-DNDEBUG", "-fPIC", "-fvisibility=hidden", "-ffunction-sections",
             "-fdata-sections", "-fstack-protector-strong", f"-ffile-prefix-map={out}=.",
             f"-ffile-prefix-map={source}=boringssl"]
    flags += ["-arch", "arm64", "-mmacosx-version-min=11.0", "-Oz"] if mac else ["-Os"]
    if target == "linux_arm64":
        flags.append("-mno-outline-atomics")

    commands = []
    objects = []
    for idx, file in enumerate(files):
        obj = out / f"{idx}.o"
        objects.append(obj)
        if file.suffix == ".cc":
            cc = ["clang++" if mac else "g++", "-std=c++17", "-fno-exceptions", "-fno-rtti"]
        else:
            cc = ["clang" if mac else "gcc"]
        commands.append(shlex.join(map(str, [*cc, *flags, "-c", file, "-o", obj])))

    tools.run(["xargs", "-0", "-P", str(jobs), "-n", "1", "sh", "-c"],
              input=("\0".join(commands) + "\0").encode())
    archive = out / "provider.a"
    tools.run(["ar", "rcs", archive, *objects])
    return archive


def combine(out, target, archive, gcc_source, tools):
    obj = out / "provider.o"
    if target == "macos_arm64":
        tools.run(["ld", "-r", "-arch", "arm64", "-platform_version", "macos",
                        "11.0", "11.0", "-u", "_dartc_boringssl_symbol",
                        "-o", obj, archive])
        return obj
    version = tools.output(["g++", "-dumpfullversion"])
    if version != "12.2.0":
        raise ValueError(f"The pinned GNU runtime source matches GCC 12.2.0, found {version}")
    runtime = out / "noexcept.o"
    tools.run(["g++", "-Os", "-fPIC", "-ffunction-sections", "-fdata-sections",
                    "-fno-exceptions", "-fno-rtti", "-c", gcc_source, "-o", runtime])
    cpp = tools.output(["g++", "-print-file-name=libstdc++.a"])
    gcc = tools.output(["gcc", "-print-libgcc-file-name"])
    tools.run(["ld", "-r", "-T", shutil.copy(HERE / "sections.ld", out), "--force-group-allocation",
                    "--gc-sections", "-u", "dartc_boringssl_symbol", "-o", obj, runtime,
                    "--start-group", archive, cpp, gcc, "--end-group"])
    return obj


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="cached BoringSSL source archive")
    parser.add_argument("--gcc-source", type=Path, help="cached GCC 12.2 functexcept.cc")
    parser.add_argument("--container", help="Linux builder with the host temporary directory mounted")
    parser.add_argument("-j", type=int, default=os.cpu_count())
    opts = parser.parse_args()
    tools = Toolchain(opts.container)
    target = target_name(tools)
    with tempfile.TemporaryDirectory() as temp:
        out = Path(temp)
        archive = checked(opts.archive, out, "source.tar.gz",
                          f"https://codeload.github.com/google/boringssl/tar.gz/{REVISION}",
                          ARCHIVE_SHA)
        subprocess.run(["tar", "-xf", archive, "-C", out], check=True)
        source = out / f"boringssl-{REVISION}"
        gcc = None if target == "macos_arm64" else checked(
            opts.gcc_source, out, "functexcept.cc", GCC_SOURCE, GCC_SHA)
        if gcc and gcc.parent != out:
            gcc = Path(shutil.copy(gcc, out))
        objects = make_objects(source, out, target, opts.j, tools)
        obj = combine(out, target, objects, gcc, tools)
        image = Image(target)
        reader = read_macho if target == "macos_arm64" else read_elf
        reader(image, obj.read_bytes())
        written = SDK / f"{target}.asset"
        written.write_bytes(image.pack())
        print(f"{written.name}  {hashlib.sha256(written.read_bytes()).hexdigest()}")


if __name__ == "__main__":
    main()
