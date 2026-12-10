"""Replay the real Actions guard without a checkout, token or hosted runner."""

from copy import deepcopy
import json
import os
from pathlib import Path
from subprocess import run
import tempfile
import sys
from textwrap import dedent
from urllib.parse import quote
import unittest

from check_evidence import check_benchmarks


WORKFLOW = Path(__file__).resolve().parents[1] / ".github/workflows/pr-checks.yml"


def guard_script():
    # Run the actual inline step, not a copy that can diverge from the workflow.
    text = WORKFLOW.read_text().split("        run: &check-pr-inputs |\n", 1)[1]
    return dedent(text.split("\n      - ", 1)[0])


CURL = '''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path

args = sys.argv[1:]
if args[args.index("--max-time") + 1] != "5" or "--location" in args:
    sys.exit(70)
if "Accept: application/vnd.github+json" not in args:
    sys.exit(71)
path = args[-1].split("/repos/synthetic/dartc/", 1)[1]
with Path(os.environ["CALLS"]).open("a") as out:
    out.write(path + "\\n")
value = json.loads(Path(os.environ["RESPONSES"]).read_text()).get(path)
if value is None:
    sys.exit(22)
print(json.dumps(value))
'''
REPO = 1433814423
MIGRATION_HEAD = "5b400e8bf2a6ec5b3efa603e255fc6ecdb4927c3"
STAGED = "b6842eed50e6523211f5f258ab41f81a9c683b6b"
MAIN = "272c44030163adce12dda0c5b5f38243db014c01"
ADVANCED_MAIN = "3f72145d0a470a7f6cdf5766f05dd2bd3a3ec4e7"
RECEIPT_HEAD = "ccb8c894dd9a667dafbb52e25414d6c2cbe422e1"
MERGE = "452dc2fc4ed28e271e114e5b5444a568b0269ba0"


def event_for(*, number=336, head=MIGRATION_HEAD, ref="main", base=MAIN, action="synchronize"):
    pr = {
        "number": number, "state": "open", "title": "docs: work", "body": None,
        "head": {"repo": {"id": REPO}, "ref": "work", "sha": head},
        "base": {"repo": {"id": REPO}, "ref": ref, "sha": base},
    }
    return {"number": number, "repository": {"id": REPO}, "pull_request": pr, "action": action}


class CurrentSnapshotTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.event_path = self.root / "event.json"
        self.calls_path = self.root / "calls"
        self.response_path = self.root / "responses.json"
        self.output_path = self.root / "github-output"
        (self.root / "curl").write_text(CURL)
        (self.root / "curl").chmod(0o755)
        self.event = event_for()
        self.actual = deepcopy(self.event["pull_request"])
        self.live_ref = "main"
        self.live_tip = MAIN
        self.parents = [MAIN, MIGRATION_HEAD]
        self.overrides = {}

    def invoke(self, job, event=None, *, merge=MERGE, parents=None, policy="merge"):
        event = event or self.event
        self.output_path.write_text("")
        self.event_path.write_text(json.dumps(event))
        self.calls_path.write_text("")
        responses = {
            f"pulls/{event['number']}": self.actual,
            f"git/ref/heads/{quote(self.live_ref, safe='/')}": {
                "ref": f"refs/heads/{self.live_ref}",
                "object": {"type": "commit", "sha": self.live_tip},
            },
            f"git/commits/{merge}": {"sha": merge, "parents": [{"sha": p} for p in (parents or self.parents)]},
        }
        responses.update(self.overrides)
        self.response_path.write_text(json.dumps(responses))
        result = run(["bash", "-c", guard_script()], cwd=self.root, capture_output=True, text=True,
                     env={**os.environ, "PATH": f"{self.root}:{os.environ['PATH']}",
                          "GITHUB_EVENT_PATH": str(self.event_path), "GITHUB_API_URL": "https://synthetic",
                          "GITHUB_REPOSITORY": "synthetic/dartc", "GITHUB_SHA": merge, "GITHUB_JOB": job,
                          "GITHUB_OUTPUT": str(self.output_path), "PR_BASE_POLICY": policy,
                          "GH_TOKEN": "synthetic", "RESPONSES": str(self.response_path),
                          "CALLS": str(self.calls_path)})
        self.calls = self.calls_path.read_text().splitlines()
        return result

    def test_current_requires_actual_tip_and_merge_parents(self):
        for job in ("code-rules", "native-smoke", "native-evidence"):
            with self.subTest(job=job):
                result = self.invoke(job)
                self.assertEqual(0, result.returncode, result.stdout + result.stderr)
                self.assertEqual(self.calls, ["pulls/336", f"git/commits/{MERGE}", "git/ref/heads/main"])
                self.assertEqual(self.output_path.read_text(), f"base={MAIN}\n")

    def test_base_advance_without_a_pr_event_base_update(self):
        self.live_tip = ADVANCED_MAIN
        # Both event and live PR association still say old base. Run identity
        # depends on different immutable synthetic merges, not that field.
        self.assertEqual(self.actual["base"]["sha"], MAIN)
        old = ("c" * 40, [MAIN, MIGRATION_HEAD], False)
        new = (MERGE, [ADVANCED_MAIN, MIGRATION_HEAD], True)
        for job in ("code-rules", "native-smoke", "native-evidence"):
            for order in ((old, new), (new, old)):
                for merge, parents, applies in order:
                    self.assertEqual(self.invoke(job, merge=merge, parents=parents).returncode == 0, applies)
                    self.assertEqual(self.output_path.read_text(), f"base={ADVANCED_MAIN}\n" if applies else "")

    def test_base_advance_between_initial_and_final_reads(self):
        self.assertEqual(self.invoke("native-smoke").returncode, 0)
        self.assertEqual(self.invoke("code-rules").returncode, 0)
        self.live_tip = ADVANCED_MAIN
        for final_job in ("code-rules", "native-evidence"):
            result = self.invoke(final_job)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("not the current target branch tip", result.stdout)

    def test_336_original_stacked_run_and_main_retarget_in_both_orders(self):
        old = event_for(ref="test/staged-pub-consumer", base=STAGED)
        new = event_for(action="edited")
        for first, second in ((old, new), (new, old)):
            for pending in (first, second):
                for job in ("code-rules", "native-smoke", "native-evidence"):
                    result = self.invoke(job, pending)
                    self.assertEqual(result.returncode == 0, pending is new)
                    if pending is old:
                        self.assertEqual(self.calls, ["pulls/336"])

    def test_344_real_merged_base_recovers_without_a_new_run(self):
        self.event = event_for(number=344, head=RECEIPT_HEAD)
        self.actual = deepcopy(self.event["pull_request"])
        self.parents = [ADVANCED_MAIN, RECEIPT_HEAD]  # Real run 48413862104.
        self.live_tip = ADVANCED_MAIN  # Latest main commit as of that run.
        for job in ("code-rules", "native-smoke", "native-evidence"):
            self.assertEqual(self.invoke(job).returncode, 0)
            self.assertEqual(self.output_path.read_text(), f"base={ADVANCED_MAIN}\n")
            self.assertNotEqual(self.invoke(job, policy="strict").returncode, 0)
            self.assertEqual(self.output_path.read_text(), "")
        self.live_tip = MAIN  # Accurate parent alone cannot override the live tip.
        self.assertNotEqual(self.invoke("native-smoke").returncode, 0)
        self.assertNotEqual(self.invoke("native-smoke", policy="unknown").returncode, 0)

    def test_metadata_edit_invalidates_code_only_and_runs_current_validation(self):
        for title, body in (("perf: unsupported claim", None), ("docs: new title", "description")):
            self.actual = deepcopy(self.event["pull_request"])
            self.actual.update(title=title, body=body)
            self.assertNotEqual(self.invoke("code-rules").returncode, 0)
            self.assertEqual(self.invoke("native-smoke").returncode, 0)
            self.assertEqual(self.invoke("native-evidence").returncode, 0)
            fresh = {**self.event, "action": "edited", "pull_request": deepcopy(self.actual)}
            self.assertEqual(self.invoke("code-rules", fresh).returncode, 0)
            self.assertEqual(bool(tuple(check_benchmarks(title, body or ""))), title.startswith("perf:"))
            # A later correction is acceptable; a late copy of the prior run is not.
            self.actual.update(title="docs: corrected", body="")
            self.assertNotEqual(self.invoke("code-rules", fresh).returncode, 0)
            corrected = {**fresh, "pull_request": deepcopy(self.actual)}
            self.assertEqual(self.invoke("code-rules", corrected).returncode, 0)
            self.assertFalse(tuple(check_benchmarks("docs: corrected", "")))

    def test_unavailable_or_malformed_reads_are_not_green(self):
        for path in ("pulls/336", "git/ref/heads/main", f"git/commits/{MERGE}"):
            self.overrides = {path: None}
            result = self.invoke("native-smoke")
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(self.calls[-1], path)

    def test_other_repo_ref_head_and_closed_pr_are_not_current(self):
        for part, key, value in (("head", "sha", ADVANCED_MAIN), ("head", "repo", None),
                                  ("head", "ref", "other"), ("base", "repo", {"id": 2}),
                                  ("base", "ref", "other"), (None, "state", "closed"),
                                  (None, "number", 339)):
            self.actual = deepcopy(self.event["pull_request"])
            (self.actual[part] if part else self.actual)[key] = value
            self.assertNotEqual(self.invoke("native-smoke").returncode, 0)
            self.assertEqual(self.calls, ["pulls/336"])

    def test_base_ref_url_encodes_each_path_component(self):
        self.live_ref = "test/space%+é"
        self.event = event_for(ref=self.live_ref)
        self.actual = deepcopy(self.event["pull_request"])
        self.assertEqual(0, self.invoke("native-smoke").returncode)
        self.assertEqual(self.calls[2], "git/ref/heads/test/space%25%2B%C3%A9")

    def test_checkout_identity_not_merge_or_wrong_parent_order(self):
        for parents in ([MIGRATION_HEAD, MAIN], [MAIN], [MAIN, MIGRATION_HEAD, ADVANCED_MAIN]):
            self.parents = parents
            self.assertNotEqual(self.invoke("native-smoke").returncode, 0)

    def test_guard_runs_before_checkout_and_again_after_required_work(self):
        workflow = WORKFLOW.read_text()
        code = workflow.split("  code-rules:\n", 1)[1].split("  native-smoke:\n", 1)[0]
        smoke = workflow.split("  native-smoke:\n", 1)[1].split("  native-evidence:\n", 1)[0]
        gate = workflow.split("  native-evidence:\n", 1)[1]
        self.assertLess(code.index("&check-pr-inputs"), code.index("uses: actions/checkout"))
        self.assertLess(smoke.index("run: *check-pr-inputs"), smoke.index("uses: actions/checkout"))
        self.assertLess(code.index("Run the code rules"), code.index("*check-pr-inputs"))
        self.assertLess(gate.index("Verify native smoke receipt"), gate.index("*check-pr-inputs"))
        self.assertNotIn("uses: actions/checkout", gate)
        self.assertIn("needs: native-smoke", gate)
        self.assertIn("if: ${{ always() }}", gate)
        self.assertEqual(code.count('BASE_SHA: ${{ steps.inputs.outputs.base }}'), 3)
        self.assertIn('git diff --check "$BASE_SHA...$actual"', code)
        self.assertLess(code.index("Test the PR input guard when it changes"), code.index("Set up Dart"))
        self.assertIn('git diff --quiet "$BASE_SHA...HEAD"', code)
        self.assertIn('tool/check_evidence.py pr "$GITHUB_EVENT_PATH" --base-sha "$BASE_SHA"', code)

    def test_final_gate_requires_success_not_skipped_or_cancelled(self):
        step = WORKFLOW.read_text().split("      - name: Verify native smoke receipt\n", 1)[1]
        step = dedent(step.split("        run: |\n", 1)[1].split("\n      - ", 1)[0])
        for native in ("", "success", "failure", "skipped", "cancelled", "abandoned"):
            result = run(["bash", "-c", step], cwd=self.root, capture_output=True,
                         text=True, env={**os.environ, "NATIVE_SMOKE_RESULT": native})
            self.assertEqual(result.returncode == 0, native == "success")

    def test_real_diff_and_evidence_use_the_effective_merge_base(self):
        repo = self.root / "repo"
        repo.mkdir()

        def git(*args, where=repo):
            return run(["git", "-c", "user.email=test@example.invalid", "-c", "user.name=Test", *args],
                       cwd=where, check=True, capture_output=True, text=True).stdout.strip()

        git("init", "-q")
        (repo / "README.md").write_text("document\n")
        lang = repo / "third_party/language"
        spec = lang / "specification"
        spec.mkdir(parents=True)
        git("init", "-q", where=lang)
        (spec / "dartLangSpec.tex").write_text("some content\n")
        git("add", ".", where=lang)
        git("commit", "-qm", "pinned spec", where=lang)
        git("add", "README.md", "third_party/language")
        git("commit", "-qm", "old target")
        old = git("rev-parse", "HEAD")

        bad_ref = "a" * 40
        (repo / "inherited.md").write_text(
            f"https://github.com/dart-lang/language/blob/{bad_ref}/specification/dartLangSpec.tex#L1  \n"
        )
        git("add", "inherited.md")
        git("commit", "-qm", "change already present in current target")
        current = git("rev-parse", "HEAD")
        (repo / "README.md").write_text("correct contribution\n")
        git("add", "README.md")
        git("commit", "-qm", "PR contribution")
        head = git("rev-parse", "HEAD")

        self.event = event_for(head=head, base=old)
        self.actual = deepcopy(self.event["pull_request"])
        self.parents = [current, head]
        self.live_tip = current
        self.assertEqual(self.invoke("code-rules").returncode, 0)
        base = self.output_path.read_text().strip().removeprefix("base=")
        self.assertEqual(base, current)
        verified = run(["git", "diff", "--check", f"{base}...{head}"], cwd=repo, capture_output=True)
        stale = run(["git", "diff", "--check", f"{old}...{head}"], cwd=repo, capture_output=True)
        self.assertEqual(verified.returncode, 0)
        self.assertNotEqual(stale.returncode, 0)

        checker = WORKFLOW.parents[2] / "tool/check_evidence.py"
        cli = [sys.executable, "-B", str(checker), "pr", str(self.event_path)]
        result = run(cli + ["--base-sha", base], cwd=repo, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        result = run(cli, cwd=repo, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("inherited.md", result.stderr)

        # A true invalid contribution remains visible against the effective base.
        (repo / "new-invalid.md").write_text((repo / "inherited.md").read_text())
        git("add", "new-invalid.md")
        git("commit", "-qm", "real invalid contribution")
        self.event["pull_request"]["head"]["sha"] = git("rev-parse", "HEAD")
        self.event_path.write_text(json.dumps(self.event))
        result = run(cli + ["--base-sha", base], cwd=repo, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("new-invalid.md", result.stderr)


if __name__ == "__main__":
    unittest.main()
