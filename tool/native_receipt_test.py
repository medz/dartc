"""Replay the native observation boundary without GitHub access."""

import base64
import copy
import json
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
                     "old-attempt", "wrong-lane-policy", "duplicate-job", "partial-list"):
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
