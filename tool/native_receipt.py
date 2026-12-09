"""Observe provenance for completed native smoke. Never a merge or reuse decision."""

import argparse
import base64
from functools import cache
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
from time import monotonic
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener
from xml.parsers.expat import ExpatError

from prepare_ci import PATCHED_ANALYZER, PATCHED_LOCK, SDK_REVISION, SDK_VERSION


PREFIX = "dartc-native-observation-v1 "
WORKFLOW = ".github/workflows/pr-checks.yml"
LANES = {"macOS ARM64": "Darwin arm64", "Linux x64": "Linux x86_64"}
SMOKE = "Link and run the native smoke cases"
REQUIRED = ("Dart code rules", "Verify native evidence")
PREP = ("Verify the PR head and runner", "Set up Dart", "Resolve pinned build inputs")
MAC_ONLY = (
    "Compile and link the native fixtures",
    "Prove the emitted wrapped-add branch and selection",
    "Validate the regular collector and its native allocator calls",
    "Check that SSA verification preserves artifact bytes",
)
INPUTS = (
    WORKFLOW,
    "dart_test.yaml",
    "tool/check_native_smoke.jq",
    "tool/ci-dependencies.lock",
    "tool/native_receipt.py",
    "tool/prepare_ci.py",
)
SOLVER_PIN = "tool/z3-macos-arm64.txt"
HOST_OVERRIDES = (
    "DARTC_TARGETS", "DARTC_LINUX_X64", "DARTC_LINUX_ARM64",
    "DARTC_LINUX_X64_IMAGE", "DARTC_LINUX_ARM64_IMAGE",
    "DARTC_SSA_CASE", "DARTC_SSA_EXTENDED",
)
MAC_TOOL_OVERRIDES = (
    "DEVELOPER_DIR", "TOOLCHAINS", "XCRUN_TOOLCHAIN", "XCRUN_SDK",
    "CCC_OVERRIDE_OPTIONS", "MACOSX_DEPLOYMENT_TARGET",
)
ACTIONS = ("opened", "reopened", "synchronize", "edited")
MAX_LOG = 512 * 1024
MAX_TOOL_PLIST = 64 * 1024
MAX_SDK_DIRECTORY_ENTRIES = 32
SHA = r"[0-9a-f]{40}"
DIGEST = r"[0-9a-f]{64}"
SAFE_LABEL = r"[a-zA-Z0-9._-]{1,80}"
CAPTURE_BUDGET_SECONDS = 2
LOG_TIME = r"(?:\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z )?"


class Unobserved(ValueError):
    """Only fixed non-sensitive diagnostics are allowed in this exception."""


def require(condition, reason):
    if not condition:
        raise Unobserved(reason)


def one(rows, reason):
    require(len(rows) == 1, reason)
    return rows[0]


def match(value, pattern):
    return isinstance(value, str) and re.fullmatch(pattern, value) is not None


def positive(value):
    return type(value) is int and value > 0


def compact(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def checked_cases(report, expected):
    events = [json.loads(line) for line in report.splitlines()]
    require(events and events[-1]["type"] == "done" and events[-1]["success"] is True,
            "incomplete Dart test report")
    suites, tests, completed = {}, {}, set()
    passed = []
    for event in events:
        kind = event["type"]
        if kind == "suite":
            suite = event["suite"]
            require(suite["id"] not in suites, "duplicate Dart suite id")
            suites[suite["id"]] = suite["path"]
        elif kind == "testStart":
            test = event["test"]
            require(test["id"] not in tests, "duplicate Dart test id")
            tests[test["id"]] = test
        elif kind == "testDone" and event["hidden"] is False:
            test_id = event["testID"]
            require(test_id not in completed and event["skipped"] is False
                    and event["result"] == "success", "unsuccessful or duplicate native case")
            completed.add(test_id)
            test = tests[test_id]
            passed.append([suites[test["suiteID"]], test["name"]])
    wanted = sorted([path, case] for path, cases in expected.items() for case in cases)
    require(wanted and len({tuple(case) for case in wanted}) == len(wanted)
            and sorted(passed) == wanted, "native case manifest did not match")
    return wanted


def code_identity(pr):
    head, base = pr["head"], pr["base"]
    code = {
        "pr": pr["number"],
        "head_sha": head["sha"],
        "head_repository_id": head["repo"]["id"],
        "base_sha": base["sha"],
        "base_repository_id": base["repo"]["id"],
        "base_ref_sha256": digest(base["ref"].encode()),
    }
    require(match(code["head_sha"], SHA) and match(code["base_sha"], SHA)
            and all(positive(code[key]) for key in ("pr", "head_repository_id", "base_repository_id")),
            "incomplete PR code identity")
    return code


def bounded_probe(deadline, label, *args):
    remaining = deadline - monotonic()
    require(remaining > 0, f"capture budget exhausted before {label}")
    try:
        # Only stdout is a tool identity; stderr may contain warnings or local paths.
        output = subprocess.check_output(args, stderr=subprocess.DEVNULL, timeout=remaining).strip()
    except subprocess.TimeoutExpired:
        raise Unobserved(f"{label} timed out") from None
    except (OSError, subprocess.CalledProcessError):
        raise Unobserved(f"{label} failed") from None
    require(output, f"{label} returned no identity")
    return output


def tool_metadata(path, label, *keys):
    try:
        require(path.is_file(), f"{label} metadata unavailable")
        with path.open("rb") as file:
            raw = file.read(MAX_TOOL_PLIST + 1)
        require(len(raw) <= MAX_TOOL_PLIST, f"{label} metadata is too large")
        data = plistlib.loads(raw)
        values = [data[key] for key in keys]
    except (OSError, plistlib.InvalidFileException, ExpatError, TypeError, KeyError):
        raise Unobserved(f"{label} metadata unavailable") from None
    require(all(match(value, SAFE_LABEL) for value in values), f"{label} metadata malformed")
    return values, digest(raw)


def resolved_directory(path, label):
    try:
        resolved = path.resolve(strict=True)
        require(resolved.is_dir(), f"{label} unavailable")
    except (OSError, RuntimeError):
        raise Unobserved(f"{label} unavailable") from None
    return resolved


def selected_mac_sdk(developer, sdkroot):
    directory = resolved_directory(developer / "Platforms/MacOSX.platform/Developer/SDKs", "macOS SDK directory")
    sdk = resolved_directory(directory / "MacOSX.sdk", "default macOS SDK")
    require(developer in directory.parents and sdk.parent == directory,
            "default macOS SDK is outside the selected Xcode")
    if sdkroot:
        explicit = Path(sdkroot)
        require(explicit.is_absolute(), "SDKROOT is not an absolute macOS SDK path")
        require(resolved_directory(explicit, "SDKROOT") == sdk,
                "SDKROOT does not match the selected Xcode's macOS SDK")
    else:
        # With no explicit SDKROOT, make no assumption about version ordering.
        # Aliases of the same installed SDK are unambiguous.
        with os.scandir(directory) as entries:
            for index, entry in enumerate(entries):
                require(index < MAX_SDK_DIRECTORY_ENTRIES, "macOS SDK directory has too many entries")
                if entry.name.endswith(".sdk"):
                    require(resolved_directory(Path(entry.path), "macOS SDK entry") == sdk,
                            "multiple macOS SDKs; an explicit matching SDKROOT is required")
    return sdk


def mac_tool_versions(probe, env):
    require(not any(env.get(key) for key in MAC_TOOL_OVERRIDES), "unsupported macOS toolchain override")
    compilers = {"cc": "clang", "cxx": "clang++"}
    require(all(shutil.which(tool, path=env.get("PATH")) == f"/usr/bin/{tool}"
                for tool in compilers.values()), "native smoke did not use the stock Apple compiler launchers")
    developer = resolved_directory(
        Path(os.fsdecode(probe("xcode-select", "/usr/bin/xcode-select", "--print-path"))),
        "selected Xcode developer directory",
    )
    require(developer.name == "Developer" and developer.parent.name == "Contents",
            "full Xcode developer directory unavailable")
    toolchain = resolved_directory(developer / "Toolchains/XcodeDefault.xctoolchain/usr/bin",
                                   "default Xcode toolchain")
    require(developer in toolchain.parents, "default toolchain is outside the selected Xcode")
    sdk = selected_mac_sdk(developer, env.get("SDKROOT"))
    xcode, _ = tool_metadata(developer.parent / "version.plist", "Xcode",
                             "CFBundleShortVersionString", "ProductBuildVersion")
    sdk_version, sdk_settings = tool_metadata(sdk / "SDKSettings.plist", "macOS SDK",
                                              "CanonicalName", "Version")
    require(sdk_version[0] == f"macosx{sdk_version[1]}", "selected SDK has no canonical macOS version")
    versions = {}
    for key, tool in compilers.items():
        version = probe(f"{tool} version", tool, "--version")
        installed = one(re.findall(rb"^InstalledDir: ([^\r\n]+)\r?$", version, re.M),
                        f"{tool} did not identify its installed toolchain")
        require(resolved_directory(Path(os.fsdecode(installed)), f"{tool} installed toolchain") == toolchain,
                f"{tool} used a different toolchain")
        versions[key] = digest(version)
    versions["xcode"] = digest(compact(xcode).encode())
    versions["sdk"] = digest(compact([sdk_version, sdk_settings]).encode())
    return versions


def capture(report):
    started = monotonic()
    deadline = started + CAPTURE_BUDGET_SECONDS

    def probe(label, *args):
        return bounded_probe(deadline, label, *args)

    env = os.environ
    event = json.loads(Path(env["GITHUB_EVENT_PATH"]).read_bytes())
    code = code_identity(event["pull_request"])
    require(env["GITHUB_EVENT_NAME"] == "pull_request" and event["action"] in ACTIONS
            and int(env["GITHUB_REPOSITORY_ID"]) == event["repository"]["id"] == code["base_repository_id"]
            and code["head_sha"] == probe("git HEAD", "git", "rev-parse", "HEAD").decode(),
            "unexpected native checkout or event")
    require(env["GITHUB_JOB"] == "native-smoke" and match(env["GITHUB_WORKFLOW_SHA"], SHA)
            and match(env["GITHUB_SHA"], SHA), "unexpected workflow identity")
    require(env["GITHUB_WORKFLOW_REF"].split("@", 1)[0] == f'{env["GITHUB_REPOSITORY"]}/{WORKFLOW}',
            "unexpected workflow file")
    run = {
        "id": int(env["GITHUB_RUN_ID"]), "attempt": int(env["GITHUB_RUN_ATTEMPT"]),
        "number": int(env["GITHUB_RUN_NUMBER"]), "job": env["GITHUB_JOB"],
        "check_run_id": int(env["NATIVE_CHECK_RUN_ID"]), "workflow_sha": env["GITHUB_WORKFLOW_SHA"],
        "merge_sha": env["GITHUB_SHA"], "action": event["action"],
    }
    require(all(positive(run[key]) for key in ("id", "attempt", "number", "check_run_id")),
            "missing GitHub run or job id")
    host = env["NATIVE_HOST"]
    uname = os.uname()
    machine = f"{uname.sysname} {uname.machine}"
    require(LANES[host] == machine and env["RUNNER_ENVIRONMENT"] == "github-hosted",
            "unexpected native runner")
    runner = {"label": env["NATIVE_RUNNER"], "image_os": env["ImageOS"],
              "image_version": env["ImageVersion"], "kernel": uname.release}
    require(all(match(value, SAFE_LABEL) for value in runner.values()), "incomplete native runner profile")
    require(env["DARTC_VERIFY_SSA"] == "1" and not any(key in env for key in HOST_OVERRIDES),
            "unexpected native test flags")
    dart = Path(shutil.which("dart")).resolve().parents[1]
    require((dart / "version").read_text().strip() == SDK_VERSION
            and (dart / "revision").read_text().strip() == SDK_REVISION
            and digest(Path("pubspec.lock").read_bytes()) == PATCHED_LOCK,
            "prepared Dart inputs did not match their pins")
    mac = machine == "Darwin arm64"
    runner["tool_versions_sha256"] = (mac_tool_versions(probe, env) if mac else {
        "cc": digest(probe("gcc version", "gcc", "--version")),
        "ld": digest(probe("ld version", "ld", "--version")),
    })
    files = INPUTS + ((SOLVER_PIN,) if mac else ())
    inputs = {path: digest(Path(path).read_bytes()) for path in files}
    recipe = {"code": code, "host": host, "machine": machine, "runner": runner,
              "inputs": inputs, "dart": [SDK_VERSION, SDK_REVISION, PATCHED_LOCK, PATCHED_ANALYZER],
              "flags": {"DARTC_VERIFY_SSA": env["DARTC_VERIFY_SSA"], "host_overrides": False},
              "cases": checked_cases(report, json.loads(env["NATIVE_CASES"]))}
    result = {"run": run, "recipe": recipe, "recipe_sha256": digest(compact(recipe).encode()),
              "report_sha256": digest(report)}
    finished = monotonic()
    require(finished < deadline, "capture budget exhausted before receipt emission")
    return {**result, "capture_ms": round(1000 * (finished - started))}


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, msg, headers, newurl):
        return None


def api_get(repository, path, *, log=False):
    # Only GET fixed GitHub API resources. Never forward API credentials to a storage redirect.
    headers = {"Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2026-03-10"}
    if token := os.environ.get("GH_TOKEN"):
        headers["Authorization"] = f"Bearer {token}"
    url = f"https://api.github.com/repos/{repository}/{path}"
    limit = MAX_LOG if log else 2 * 1024 * 1024
    try:
        response = build_opener(NoRedirect).open(Request(url, headers=headers), timeout=8)
    except HTTPError as exc:
        with exc:
            target = exc.headers.get("Location") if exc.code == 302 else None
        if not (log and target and urlsplit(target).scheme == "https" and urlsplit(target).hostname):
            raise
        response = build_opener(NoRedirect).open(Request(target), timeout=8)
    with response:
        data = response.read(limit + 1)
    require(len(data) <= limit, "GitHub read exceeded observation size limit")
    return data if log else json.loads(data)


def success(row):
    return row["status"] == "completed" and row["conclusion"] == "success"


def step(job, name):
    return one([item for item in job["steps"] if item["name"] == name], "missing or duplicate job step")


def from_log(data):
    log = data.decode("utf-8")
    lines = re.findall(rf"^{LOG_TIME}{PREFIX}(\{{[^\r\n]+\}})\r?$", log, re.M)
    receipt = json.loads(one(lines, "missing or duplicate shadow receipt in native smoke step"))
    # The pre-existing jq assertion also prints the exact successful case names.
    cases = re.findall(rf"^{LOG_TIME}Linked and ran ([^\r\n]+) \[([^\]\r\n]+)\]\r?$", log, re.M)
    require(sorted([path, name] for name, path in cases) == receipt["recipe"]["cases"],
            "receipt did not match the assertion's logged native cases")
    return receipt


@cache
def committed_digest(revision, path):
    return digest(subprocess.check_output(["git", "show", f"{revision}:{path}"], stderr=subprocess.DEVNULL,
                                          timeout=3))


def observe(get, repository, run_id, attempt):
    get = cache(get)
    run = get(f"actions/runs/{run_id}/attempts/{attempt}")
    workflow = get(f"actions/workflows/{WORKFLOW.rsplit('/', 1)[-1]}")
    require(success(run) and run["id"] == run_id and run["run_attempt"] == attempt
            and run["workflow_id"] == workflow["id"] and run["path"] == workflow["path"] == WORKFLOW
            and run["event"] == "pull_request", "not a successful exact PR checks attempt")
    pr = one(run["pull_requests"], "ambiguous or missing PR association")
    code = code_identity(pr)
    require(run["head_sha"] == code["head_sha"] and run["head_repository"]["id"] == code["head_repository_id"]
            and run["repository"]["id"] == code["base_repository_id"],
            "run code identity did not match its PR")
    rows = get(f"actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100")
    require(len(rows["jobs"]) == rows["total_count"], "incomplete jobs list")
    names = REQUIRED + tuple(f"Native smoke ({lane})" for lane in LANES)
    jobs = {name: one([job for job in rows["jobs"] if job["name"] == name],
                      "missing or duplicate required job") for name in names}
    require(all(success(job) and job["run_id"] == run_id and job["run_attempt"] == attempt
                and job["head_sha"] == code["head_sha"] for job in jobs.values()),
            "required jobs were not all successful in this attempt")
    receipts = {}
    shared_source = None
    for lane, machine in LANES.items():
        job = jobs[f"Native smoke ({lane})"]
        smoke = step(job, SMOKE)
        require(success(smoke) and all(success(step(job, name)) for name in PREP),
                "native smoke or preparation did not succeed")
        for name in MAC_ONLY:
            lane_step = step(job, name)
            require(success(lane_step) if lane == "macOS ARM64" else lane_step["conclusion"] == "skipped",
                    "native lane steps did not match policy")
        receipt = from_log(get(f"actions/jobs/{job['id']}/steps/{smoke['number']}/logs", log=True))
        source, recipe = receipt["run"], receipt["recipe"]
        check_id = source["check_run_id"]
        require(positive(check_id)
                and job["check_run_url"] == f"https://api.github.com/repos/{repository}/check-runs/{check_id}",
                "receipt check run did not match the native job")
        check = get(f"check-runs/{check_id}")
        require(source["id"] == run_id and source["attempt"] == attempt and source["number"] == run["run_number"]
                and source["job"] == "native-smoke" and source["action"] in ACTIONS
                and match(source["workflow_sha"], SHA) and match(source["merge_sha"], SHA)
                and check["id"] == source["check_run_id"] and check["name"] == job["name"]
                and check["check_suite"]["id"] == run["check_suite_id"] and check["app"]["slug"] == "github-actions"
                and check["head_sha"] in (code["head_sha"], source["merge_sha"]) and success(check),
                "receipt is not bound to the workflow job and check suite")
        origin = tuple(source[key] for key in ("merge_sha", "workflow_sha", "action"))
        require(shared_source is None or shared_source == origin, "native lanes disagreed on workflow source")
        shared_source = origin
        runner = recipe["runner"]
        tools = runner["tool_versions_sha256"]
        require(recipe["code"] == code and recipe["host"] == lane and recipe["machine"] == machine
                and job["labels"] == [runner["label"]]
                and all(match(runner[key], SAFE_LABEL) for key in ("label", "image_os", "image_version", "kernel"))
                and set(tools) == ({"cc", "cxx", "xcode", "sdk"} if lane == "macOS ARM64" else {"cc", "ld"})
                and all(match(value, DIGEST) for value in tools.values())
                and recipe["dart"] == [SDK_VERSION, SDK_REVISION, PATCHED_LOCK, PATCHED_ANALYZER]
                and recipe["flags"] == {"DARTC_VERIFY_SSA": "1", "host_overrides": False}
                and recipe["cases"] and recipe["cases"] == sorted(recipe["cases"])
                and len({tuple(case) for case in recipe["cases"]}) == len(recipe["cases"])
                and match(receipt["report_sha256"], DIGEST)
                and type(receipt["capture_ms"]) is int
                and 0 <= receipt["capture_ms"] <= 1000 * CAPTURE_BUDGET_SECONDS
                and receipt["recipe_sha256"] == digest(compact(recipe).encode()),
                "receipt recipe is inconsistent with the run")
        files = INPUTS + ((SOLVER_PIN,) if lane == "macOS ARM64" else ())
        require(recipe["inputs"] == {path: committed_digest(code["head_sha"], path) for path in files},
                "checked-out recipe disagreed with recorded Git objects")
        merge = get(f"git/commits/{source['merge_sha']}")
        require(merge["sha"] == source["merge_sha"]
                and [parent["sha"] for parent in merge["parents"]] == [code["base_sha"], code["head_sha"]],
                "workflow merge commit does not match the observed base and head")
        effective = get(f"contents/{WORKFLOW}?ref={source['workflow_sha']}")
        require(source["workflow_sha"] in (source["merge_sha"], code["head_sha"])
                and effective["encoding"] == "base64"
                and digest(base64.b64decode(effective["content"])) == recipe["inputs"][WORKFLOW],
                "effective workflow differs from the checked-out workflow")
        receipts[lane] = {"cases": len(recipe["cases"]), "recipe_sha256": receipt["recipe_sha256"],
                          "capture_ms": receipt["capture_ms"], "job_id": job["id"]}
    return {"result": "observed", "run_id": run_id, "attempt": attempt, "lanes": receipts,
            "required_checks_verified": False, "reuse_authorized": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="mode", required=True)
    emit = sub.add_parser("capture", help="append to a successful native smoke step")
    emit.add_argument("report", type=Path)
    read = sub.add_parser("observe", help="read the exact GitHub attempt and its step logs")
    read.add_argument("run_id", type=int)
    read.add_argument("attempt", type=int)
    read.add_argument("--repository", default="medz/dartc")
    args = parser.parse_args()
    try:
        if args.mode == "capture":
            require(args.report.stat().st_size <= MAX_LOG, "test report exceeded observation size limit")
            print(PREFIX + compact(capture(args.report.read_bytes())))
        else:
            require(match(args.repository, r"[a-zA-Z0-9_][a-zA-Z0-9._-]*/[a-zA-Z0-9_][a-zA-Z0-9._-]*") and positive(args.run_id)
                    and positive(args.attempt), "invalid GitHub attempt selector")
            print(compact(observe(lambda path, **kw: api_get(args.repository, path, **kw),
                                  args.repository, args.run_id, args.attempt)))
    except (KeyError, TypeError, ValueError, OSError, subprocess.SubprocessError, AttributeError) as error:
        # Do not expose environment contents, auth headers, redirect URLs, or raw reports.
        detail = (str(error) if isinstance(error, Unobserved) else
                  f"GitHub HTTP {error.code}" if isinstance(error, HTTPError) else type(error).__name__)
        print(f"Native provenance unavailable ({detail}).", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
