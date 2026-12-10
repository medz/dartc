"""Install the unpacked Pub release into a separate consumer on a supported host."""

import json
import os
import platform
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit


CHECKOUT = Path(__file__).resolve().parents[1]
FIXTURE = CHECKOUT / "test/driver/release_pub"


def resolve(project, package, env, offline=False):
    shutil.copytree(FIXTURE, project)
    (project / "pubspec.yaml").write_text(
        "name: release_consumer\nenvironment:\n  sdk: ^3.14.0\n"
        "dependencies:\n  dartc:\n    path: ../dartc\n"
    )
    subprocess.run(["dart", "pub", "get", *(["--offline"] if offline else [])],
                   cwd=project, env=env, check=True)
    config = project / ".dart_tool/package_config.json"
    roots = {p["name"]: Path(unquote(urlsplit(urljoin(config.as_uri(), p["rootUri"])).path)).resolve()
             for p in json.loads(config.read_text())["packages"]}
    if roots.pop("dartc") != package or roots.pop("release_consumer") != project:
        raise ValueError(f"{config}: Pub did not resolve the staged package and external consumer")
    if any(not path.is_relative_to(env["PUB_CACHE"]) for path in roots.values()):
        raise ValueError(f"{config}: resolved a dependency outside the fresh Pub cache")


def output(program, expected, project):
    actual = subprocess.check_output([project / program], cwd=project, text=True)
    if actual != expected:
        raise ValueError(f"{program} printed {actual!r}, expected {expected!r}")
    print(f"{program}: {actual.rstrip()}")


def smoke(archive, root):
    if root.is_relative_to(CHECKOUT):
        raise ValueError("set TMPDIR outside the checkout for the Pub consumer")
    package = root / "dartc"
    package.mkdir()
    subprocess.run(["tar", "-xzf", archive, "-C", package], check=True)
    if (package / ".pubignore").exists() or (package / "src").exists():
        raise ValueError("the Pub archive includes checkout-only files")
    env = {**os.environ, "PUB_CACHE": str(root / "cache"), "DART_SUPPRESS_ANALYTICS": "true"}
    project = root / "consumer"
    resolve(project, package, env)
    subprocess.run(["dart", "run", "dartc", "program.dart", "-DBUILDER=cli", "-o", "from_cli"],
                   cwd=project, env=env, check=True)
    output("from_cli", "cli: 42\n", project)
    subprocess.run(["dart", "run", "compile.dart"], cwd=project, env=env, check=True)
    output("from_api", "api: 42\n", project)
    subprocess.run(["cc", "-std=c11", "-Werror=implicit-function-declaration", "caller.c", "add.o",
                    "-lm", "-o", "from_c"], cwd=project, check=True)
    output("from_c", "-4\n", project)

    system = {"Darwin": "macos", "Linux": "linux"}[platform.system()]
    arch = {"arm64": "arm64", "aarch64": "arm64", "x86_64": "x64"}[platform.machine()]
    name = "libdartc.dylib" if system == "macos" else "libdartc.so"
    asset = Path("native") / f"{system}_{arch}" / name
    (package / asset).unlink()
    # A second project cannot reuse the first project's native hook output.
    broken = root / "missing_asset"
    resolve(broken, package, env, offline=True)
    run = subprocess.run(["dart", "run", "dartc", "program.dart", "-o", "unexpected"],
                         cwd=broken, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if not run.returncode or str(asset) not in run.stdout or (broken / "unexpected").exists():
        raise ValueError(f"expected a missing {asset} failure with no output: {run.returncode}\n{run.stdout}")
    print(f"{system}_{arch}: missing {asset} refused (exit {run.returncode}), no executable")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="dartc-pub-") as work:
        smoke(Path(sys.argv[1]).resolve(), Path(work).resolve())
