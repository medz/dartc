"""Replay the native observation boundary without GitHub access."""

import base64
import copy
import json
from pathlib import Path
import plistlib
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import native_receipt as receipt


REPO = "medz/dartc"
HEAD, BASE, MERGE = "a" * 40, "b" * 40, "c" * 40
RUN, ATTEMPT, NUMBER, SUITE, REPO_ID = 1001, 2, 101, 201, 301
CASES = {"test/driver/one_test.dart": ["one", "two"]}
SUCCESS = {"status": "completed", "conclusion": "success"}


def report():
    events = [
        {"type": "suite", "suite": {"id": 0, "path": next(iter(CASES))}},
        {"type": "testStart", "test": {"id": 1, "suiteID": 0, "name": "one"}},
        {"type": "testStart", "test": {"id": 2, "suiteID": 0, "name": "two"}},
        {"type": "testDone", "testID": 1, "hidden": False, "skipped": False, "result": "success"},
        {"type": "testDone", "testID": 2, "hidden": False, "skipped": False, "result": "success"},
        {"type": "testDone", "testID": 99, "hidden": True, "skipped": False, "result": "success"},
        {"type": "done", "success": True},
    ]
    return events


def report_bytes(events):
    return "\n".join(map(json.dumps, events)).encode()


class ReportTest(unittest.TestCase):
    def test_checks_only_visible_successful_cases(self):
        self.assertEqual(receipt.checked_cases(report_bytes(report()), CASES),
                         [[next(iter(CASES)), name] for name in ("one", "two")])

    def test_rejects_incomplete_skips_failure_duplicate_or_different_cases(self):
        for mode in ("incomplete", "skip", "failure", "duplicate", "wrong-name", "wrong-path", "missing"):
            with self.subTest(mode=mode):
                events = report()
                if mode == "incomplete":
                    events.pop()
                elif mode == "skip":
                    events[3]["skipped"] = True
                elif mode == "failure":
                    events[4]["result"] = "failure"
                elif mode == "duplicate":
                    events.insert(4, events[3])
                elif mode == "wrong-name":
                    events[1]["test"]["name"] = "other"
                elif mode == "wrong-path":
                    events[0]["suite"]["path"] = "test/driver/other_test.dart"
                else:
                    events.pop(4)
                with self.assertRaises(ValueError):
                    receipt.checked_cases(report_bytes(events), CASES)


class ProbeTest(unittest.TestCase):
    def test_probes_share_the_deadline(self):
        with patch.object(receipt, "monotonic", side_effect=[0.5, 1.5, 2.0]), patch.object(
                receipt.subprocess, "check_output", return_value=b"identity\n") as command:
            self.assertEqual(receipt.bounded_probe(2.0, "clang version", "clang", "--version"), b"identity")
            self.assertEqual(receipt.bounded_probe(2.0, "clang++ version", "clang++", "--version"), b"identity")
            with self.assertRaisesRegex(receipt.Unobserved, "^capture budget exhausted before xcode-select$"):
                receipt.bounded_probe(2.0, "xcode-select", "/usr/bin/xcode-select")
        self.assertEqual([call.kwargs["timeout"] for call in command.call_args_list], [1.5, 0.5])
        self.assertTrue(all(call.kwargs["stderr"] == subprocess.DEVNULL for call in command.call_args_list))

    def test_failed_and_timed_out_probe_diagnostics_never_include_subprocess_data(self):
        args = ("/private/example-sensitive-command", "example-sensitive-argument")
        for failure, expected in (
            (subprocess.TimeoutExpired(args, 2, output=b"example-sensitive-output"), "clang version timed out"),
            (subprocess.CalledProcessError(1, args, output=b"example-sensitive-output"), "clang version failed"),
            (OSError("example-sensitive-error"), "clang version failed"),
        ):
            with self.subTest(failure=type(failure).__name__), patch.object(
                    receipt, "monotonic", return_value=0), patch.object(
                    receipt.subprocess, "check_output", side_effect=failure):
                with self.assertRaisesRegex(receipt.Unobserved, f"^{expected}$"):
                    receipt.bounded_probe(2.0, "clang version", *args)
        with patch.object(receipt, "monotonic", return_value=0), patch.object(
                receipt.subprocess, "check_output", return_value=b"\n"):
            with self.assertRaisesRegex(receipt.Unobserved, "^clang version returned no identity$"):
                receipt.bounded_probe(2.0, "clang version", *args)


class MacIdentityTest(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        self.developer = root / "Example Xcode.app/Contents/Developer"
        self.sdk = self.developer / "Platforms/MacOSX.platform/Developer/SDKs/MacOSX15.5.sdk"
        self.sdk.mkdir(parents=True)
        self.sdk_alias = self.sdk.parent / "MacOSX.sdk"
        self.sdk_alias.symlink_to(self.sdk.name)
        (self.sdk.parent / "MacOSX15.sdk").symlink_to(self.sdk.name)
        self.toolchain = self.developer / "Toolchains/XcodeDefault.xctoolchain/usr/bin"
        self.toolchain.mkdir(parents=True)
        self.launchers = patch.object(receipt.shutil, "which", side_effect=lambda tool, **_: f"/usr/bin/{tool}")
        self.launchers.start()
        self.addCleanup(self.launchers.stop)
        self.xcode_metadata = self.developer.parent / "version.plist"
        self.sdk_metadata = self.sdk / "SDKSettings.plist"
        self.xcode_metadata.write_bytes(plistlib.dumps({
            "CFBundleShortVersionString": "16.4", "ProductBuildVersion": "16F6",
        }))
        self.sdk_metadata.write_bytes(plistlib.dumps({"CanonicalName": "macosx15.5", "Version": "15.5"}))
        self.probes = []

    def probe(self, label, *args):
        self.probes.append((label, args))
        return {
            "clang version": f"clang c compiler\nInstalledDir: {self.toolchain}".encode(),
            "clang++ version": f"clang cxx compiler\nInstalledDir: {self.toolchain}".encode(),
            "xcode-select": str(self.developer).encode(),
        }[label]

    def test_selected_xcode_and_sdk_metadata_preserve_all_four_tool_identities(self):
        tools = receipt.mac_tool_versions(self.probe, {"SDKROOT": str(self.sdk)})
        self.assertEqual(set(tools), {"cc", "cxx", "xcode", "sdk"})
        self.assertTrue(all(receipt.match(value, receipt.DIGEST) for value in tools.values()))
        self.assertEqual(self.probes, [
            ("xcode-select", ("/usr/bin/xcode-select", "--print-path")),
            ("clang version", ("clang", "--version")),
            ("clang++ version", ("clang++", "--version")),
        ])
        self.assertEqual(receipt.mac_tool_versions(self.probe, {}), tools)
        self.xcode_metadata.write_bytes(plistlib.dumps({
            "CFBundleShortVersionString": "16.4", "ProductBuildVersion": "16F7",
        }))
        self.sdk_metadata.write_bytes(plistlib.dumps({
            "CanonicalName": "macosx15.5", "Version": "15.5", "PlatformSpecificProperty": "changed",
        }))
        changed = receipt.mac_tool_versions(self.probe, {})
        self.assertNotEqual(changed["xcode"], tools["xcode"])
        self.assertNotEqual(changed["sdk"], tools["sdk"])
        self.assertEqual(changed["cc"], tools["cc"])
        self.assertEqual(changed["cxx"], tools["cxx"])

    def test_distinct_sdks_require_an_explicit_matching_absolute_sdkroot(self):
        other = self.sdk.parent / "MacOSX15.4.sdk"
        other.mkdir()
        with self.assertRaisesRegex(receipt.Unobserved, "^multiple macOS SDKs;"):
            receipt.mac_tool_versions(self.probe, {})
        self.assertEqual(self.probes, [("xcode-select", ("/usr/bin/xcode-select", "--print-path"))])
        with self.assertRaisesRegex(receipt.Unobserved, "^SDKROOT is not an absolute"):
            receipt.mac_tool_versions(self.probe, {"SDKROOT": self.sdk.name})
        with self.assertRaisesRegex(receipt.Unobserved, "^SDKROOT does not match"):
            receipt.mac_tool_versions(self.probe, {"SDKROOT": str(other)})
        tools = receipt.mac_tool_versions(self.probe, {"SDKROOT": str(self.sdk)})
        self.assertEqual(set(tools), {"cc", "cxx", "xcode", "sdk"})

    def test_rejects_external_default_dangling_alias_and_oversized_sdk_directory(self):
        outside = self.developer / "External.sdk"
        outside.mkdir()
        self.sdk_alias.unlink()
        self.sdk_alias.symlink_to(outside)
        with self.assertRaisesRegex(receipt.Unobserved, "^default macOS SDK is outside"):
            receipt.mac_tool_versions(self.probe, {})
        self.sdk_alias.unlink()
        self.sdk_alias.symlink_to(self.sdk.name)
        dangling = self.sdk.parent / "MacOSXBroken.sdk"
        dangling.symlink_to("missing")
        with self.assertRaisesRegex(receipt.Unobserved, "^macOS SDK entry unavailable"):
            receipt.mac_tool_versions(self.probe, {})
        dangling.unlink()
        for index in range(receipt.MAX_SDK_DIRECTORY_ENTRIES):
            (self.sdk.parent / f"other-{index}").touch()
        with self.assertRaisesRegex(receipt.Unobserved, "^macOS SDK directory has too many entries"):
            receipt.mac_tool_versions(self.probe, {})

    def test_rejects_override_nonstock_launcher_or_different_installed_compiler(self):
        for override in receipt.MAC_TOOL_OVERRIDES:
            with self.subTest(override=override), self.assertRaisesRegex(
                    receipt.Unobserved, "^unsupported macOS toolchain override$"):
                receipt.mac_tool_versions(self.probe, {override: "synthetic"})
        with patch.object(receipt.shutil, "which", return_value="/custom/clang"):
            with self.assertRaisesRegex(receipt.Unobserved, "^native smoke did not use the stock Apple"):
                receipt.mac_tool_versions(self.probe, {})
        self.assertEqual(self.probes, [])

        def wrong_install(label, *args):
            if label == "clang++ version":
                return f"clang cxx compiler\nInstalledDir: {self.developer}".encode()
            return self.probe(label, *args)

        with self.assertRaisesRegex(receipt.Unobserved, r"^clang\+\+ used a different toolchain$"):
            receipt.mac_tool_versions(wrong_install, {})

    def test_missing_malformed_or_mismatched_tool_metadata_cannot_emit_an_identity(self):
        other = self.sdk.parent / "Other.sdk"
        other.mkdir()
        with self.assertRaisesRegex(receipt.Unobserved, "^SDKROOT does not match"):
            receipt.mac_tool_versions(self.probe, {"SDKROOT": str(other)})
        other.rmdir()
        original = self.sdk_metadata.read_bytes()
        for data, expected in (
            (b"x" * (receipt.MAX_TOOL_PLIST + 1), "macOS SDK metadata is too large"),
            (b"<plist><dict></plist>", "macOS SDK metadata unavailable"),
            (plistlib.dumps({"CanonicalName": "macosx15.5"}), "macOS SDK metadata unavailable"),
            (plistlib.dumps({"CanonicalName": "macosx15.5", "Version": "has spaces"}), "macOS SDK metadata malformed"),
            (plistlib.dumps({"CanonicalName": "iphoneos15.5", "Version": "15.5"}), "selected SDK has no canonical macOS version"),
        ):
            self.sdk_metadata.write_bytes(data)
            with self.subTest(expected=expected), self.assertRaisesRegex(receipt.Unobserved, f"^{expected}$"):
                receipt.mac_tool_versions(self.probe, {})
        self.sdk_metadata.write_bytes(original)
        self.xcode_metadata.unlink()
        with self.assertRaisesRegex(receipt.Unobserved, "^Xcode metadata unavailable$"):
            receipt.mac_tool_versions(self.probe, {})


def git_content(_, path):
    return receipt.digest(path.encode())


def synthetic():
    pr = {"number": 338, "head": {"sha": HEAD, "repo": {"id": REPO_ID}},
          "base": {"ref": "main", "sha": BASE, "repo": {"id": REPO_ID}}}
    workflow = {"id": 501, "path": receipt.WORKFLOW}
    run = {**SUCCESS, "id": RUN, "run_attempt": ATTEMPT, "run_number": NUMBER, "workflow_id": workflow["id"],
           "path": workflow["path"], "event": "pull_request", "head_sha": HEAD, "check_suite_id": SUITE,
           "repository": {"id": REPO_ID}, "head_repository": {"id": REPO_ID}, "pull_requests": [pr]}
    jobs, evidence = [], {}
    rows = {"actions/workflows/pr-checks.yml": workflow, f"actions/runs/{RUN}/attempts/{ATTEMPT}": run,
            f"actions/runs/{RUN}/attempts/{ATTEMPT}/jobs?per_page=100": {"total_count": 4, "jobs": jobs},
            f"git/commits/{MERGE}": {"sha": MERGE, "parents": [{"sha": BASE}, {"sha": HEAD}]},
            f"contents/{receipt.WORKFLOW}?ref={MERGE}": {
                "encoding": "base64", "content": base64.b64encode(receipt.WORKFLOW.encode()).decode()}}
    for index, (lane, machine) in enumerate(receipt.LANES.items(), start=1):
        job_id, check_id = 600 + index, 700 + index
        name = f"Native smoke ({lane})"
        mac = lane == "macOS ARM64"
        runner = "macos-15" if mac else "ubuntu-24.04"
        steps = []
        for number, step_name in enumerate(receipt.PREP + receipt.MAC_ONLY + (receipt.SMOKE,), start=3):
            step_status = {**SUCCESS}
            if not mac and step_name in receipt.MAC_ONLY:
                step_status["conclusion"] = "skipped"
            steps.append({**step_status, "name": step_name, "number": number})
        jobs.append({**SUCCESS, "id": job_id, "run_id": RUN, "run_attempt": ATTEMPT, "head_sha": HEAD,
                     "name": name, "check_run_url": f"https://api.github.com/repos/{REPO}/check-runs/{check_id}",
                     "labels": [runner], "steps": steps})
        rows[f"check-runs/{check_id}"] = {**SUCCESS, "id": check_id, "name": name, "head_sha": HEAD,
                                         "check_suite": {"id": SUITE}, "app": {"slug": "github-actions"}}
        source = {"id": RUN, "attempt": ATTEMPT, "number": NUMBER, "check_run_id": check_id, "job": "native-smoke",
                  "merge_sha": MERGE, "workflow_sha": MERGE, "action": "edited"}
        profile = {"label": runner, "image_os": runner, "image_version": "20261201.1", "kernel": "12.3",
                   "tool_versions_sha256": {tool: "d" * 64 for tool in
                                            (("cc", "cxx", "xcode", "sdk") if mac else ("cc", "ld"))}}
        files = receipt.INPUTS + ((receipt.SOLVER_PIN,) if mac else ())
        recipe = {"code": receipt.code_identity(pr), "host": lane, "machine": machine, "runner": profile,
                  "inputs": {path: git_content(HEAD, path) for path in files},
                  "dart": [receipt.SDK_VERSION, receipt.SDK_REVISION, receipt.PATCHED_LOCK, receipt.PATCHED_ANALYZER],
                  "flags": {"DARTC_VERIFY_SSA": "1", "host_overrides": False},
                  "cases": [[next(iter(CASES)), "one"], [next(iter(CASES)), "two"]] if mac else
                           [[next(iter(CASES)), "one"]]}
        path = f"actions/jobs/{job_id}/steps/{steps[-1]['number']}/logs"
        evidence[path] = {"run": source, "recipe": recipe, "report_sha256": "e" * 64, "capture_ms": 15}
    for name in receipt.REQUIRED:
        jobs.append({**SUCCESS, "run_id": RUN, "run_attempt": ATTEMPT, "head_sha": HEAD, "name": name})
    return rows, evidence, jobs


def log(proof):
    proof = {**proof, "recipe_sha256": receipt.digest(receipt.compact(proof["recipe"]).encode())}
    ts = "2026-12-09T12:45:03.8543182Z "
    cases = [f"{ts}Linked and ran {name} [{path}]" for path, name in proof["recipe"]["cases"]]
    return "\r\n".join([*cases, ts + receipt.PREFIX + receipt.compact(proof), ""]).encode()


class AttemptTest(unittest.TestCase):
    def run_observation(self, rows, evidence):
        requests = []

        def read(path, *, log=False):
            requests.append(path)
            return evidence[path] if log else copy.deepcopy(rows[path])

        with patch.object(receipt, "committed_digest", git_content):
            result = receipt.observe(read, REPO, RUN, ATTEMPT)
        return result, requests

    def test_blind_attempt_receipts_bind_distinct_actions_job_and_check_ids(self):
        rows, evidence, _ = synthetic()
        expected = {path: log(proof) for path, proof in evidence.items()}
        result, requests = self.run_observation(rows, expected)
        self.assertFalse(result["required_checks_verified"])
        self.assertFalse(result["reuse_authorized"])
        self.assertEqual(result["lanes"]["macOS ARM64"]["cases"], 2)
        self.assertEqual(result["lanes"]["Linux x64"]["cases"], 1)
        for request in (*expected, "check-runs/701", "check-runs/702"):
            self.assertIn(request, requests)
        self.assertEqual(requests.count(f"git/commits/{MERGE}"), 1)

    def test_attempt_run_check_and_lane_negative_controls(self):
        for mode in ("canceled-native", "skipped-gate", "partial-rerun", "wrong-workflow", "other-suite",
                     "other-app", "other-provenance", "wrong-base", "wrong-head", "missing-marker",
                     "duplicate-marker", "no-execution-log", "different-recipe", "different-sdk",
                     "different-flags", "wrong-runner", "different-branch", "wrong-effective-workflow",
                     "old-attempt", "wrong-lane-policy", "duplicate-job", "partial-list", "over-budget"):
            with self.subTest(mode=mode):
                rows, evidence, jobs = synthetic()
                path, mac = next(iter(evidence.items()))
                run = rows[f"actions/runs/{RUN}/attempts/{ATTEMPT}"]
                jobs_response = rows[f"actions/runs/{RUN}/attempts/{ATTEMPT}/jobs?per_page=100"]
                if mode == "canceled-native":
                    jobs[0].update(conclusion="cancelled", steps=[])
                elif mode == "skipped-gate":
                    jobs[-1]["conclusion"] = "skipped"
                elif mode == "partial-rerun":
                    jobs[0]["run_attempt"] = 1
                elif mode == "wrong-workflow":
                    run["workflow_id"] = 999
                elif mode == "other-suite":
                    rows["check-runs/701"]["check_suite"]["id"] = 999
                elif mode == "other-app":
                    rows["check-runs/701"]["app"]["slug"] = "unrelated"
                elif mode == "other-provenance":
                    mac["run"]["check_run_id"] = 702
                elif mode == "wrong-base":
                    rows[f"git/commits/{MERGE}"]["parents"][0]["sha"] = "d" * 40
                elif mode == "wrong-head":
                    mac["recipe"]["code"]["head_sha"] = "d" * 40
                elif mode == "different-recipe":
                    mac["recipe"]["inputs"][receipt.WORKFLOW] = "f" * 64
                elif mode == "different-sdk":
                    mac["recipe"]["dart"][0] = "3.15.0"
                elif mode == "different-flags":
                    mac["recipe"]["flags"]["DARTC_VERIFY_SSA"] = "0"
                elif mode == "wrong-runner":
                    mac["recipe"]["runner"]["label"] = "macos-latest"
                elif mode == "different-branch":
                    run["pull_requests"][0]["base"]["ref"] = "release"
                elif mode == "wrong-effective-workflow":
                    rows[f"contents/{receipt.WORKFLOW}?ref={MERGE}"]["content"] = "c3RhbGU="
                elif mode == "old-attempt":
                    mac["run"]["attempt"] = 1
                elif mode == "over-budget":
                    mac["capture_ms"] = 1000 * receipt.CAPTURE_BUDGET_SECONDS + 1
                elif mode == "wrong-lane-policy":
                    jobs[0]["steps"][-2]["conclusion"] = "skipped"
                elif mode == "duplicate-job":
                    jobs.append(copy.deepcopy(jobs[0]))
                    jobs_response["total_count"] += 1
                elif mode == "partial-list":
                    jobs_response["total_count"] += 1
                fixtures = {name: log(record) for name, record in evidence.items()}
                if mode == "missing-marker":
                    fixtures[path] = b"old step without provenance"
                if mode == "duplicate-marker":
                    fixtures[path] += fixtures[path]
                if mode == "no-execution-log":
                    fixtures[path] = next(line for line in fixtures[path].split(b"\r\n")
                                          if receipt.PREFIX.encode() in line)
                with self.assertRaises(ValueError):
                    self.run_observation(rows, fixtures)

    def test_recipe_is_stable_across_producing_attempts_and_report_times(self):
        _, evidence, _ = synthetic()
        mac = next(iter(evidence.values()))
        before = receipt.from_log(log(mac))
        mac["run"]["id"] += 1
        mac["run"]["attempt"] += 1
        mac["capture_ms"] += 13
        mac["report_sha256"] = "f" * 64
        after = receipt.from_log(log(mac))
        self.assertEqual(before["recipe_sha256"], after["recipe_sha256"])
        mac["recipe"]["runner"]["image_version"] = "20261210.9"
        self.assertNotEqual(before["recipe_sha256"], receipt.from_log(log(mac))["recipe_sha256"])


if __name__ == "__main__":
    unittest.main()
