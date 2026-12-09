"""Replay the preview's real command against a small, pinned Git history."""

import json
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github/workflows"


class PreviewTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        directory = tempfile.TemporaryDirectory()
        cls.addClassCleanup(directory.cleanup)
        cls.root = Path(directory.name)
        cls.repo = cls.root / "repo"
        cls.repo.mkdir()
        cls.git(cls.repo, "init", "-q")
        language = cls.repo / "third_party/language"
        (language / "specification").mkdir(parents=True)
        cls.git(language, "init", "-q")
        (language / "specification/dartLangSpec.tex").write_text("A clause.\n")
        cls.git(language, "add", ".")
        cls.spec = cls.commit(language, "Pinned specification")
        cls.git(cls.repo, "update-index", "--add", "--cacheinfo", f"160000,{cls.spec},third_party/language")
        cls.old_base = cls.commit(cls.repo, "Pin the language")
        (cls.repo / "inherited.md").write_text(cls.citation("1" * 40))
        cls.git(cls.repo, "add", "inherited.md")
        cls.base = cls.commit(cls.repo, "Existing citation")
        (cls.repo / "proposal.md").write_text(cls.citation(cls.spec))
        cls.git(cls.repo, "add", "proposal.md")
        cls.head = cls.commit(cls.repo, "Propose a change")

    @staticmethod
    def git(repo, *arguments):
        return subprocess.check_output(
            ["git", "-C", str(repo), *arguments], text=True
        ).strip()

    @classmethod
    def commit(cls, repo, message):
        cls.git(
            repo, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
            "-c", "commit.gpgsign=false", "commit", "-qm", message,
        )
        return cls.git(repo, "rev-parse", "HEAD")

    @staticmethod
    def citation(revision):
        return f"https://github.com/dart-lang/language/blob/{revision}/specification/dartLangSpec.tex#L1\n"

    def event(self, action="edited", changes=None):
        return {
            "action": action,
            "number": 7,
            "repository": {"id": 12},
            "pull_request": {
                "number": 7,
                "head": {"sha": self.head},
                "base": {"repo": {"id": 12}, "ref": "main", "sha": self.base},
                "title": "docs: check evidence",
                "body": self.citation(self.spec),
            },
            "changes": {"title": {"from": "Old title"}} if changes is None else changes,
        }

    def check(self, event, mode="pr-preview"):
        payload = self.root / "event.json"
        payload.write_text(json.dumps(event))
        return subprocess.run(
            [sys.executable, "-B", str(ROOT / "tool/check_evidence.py"), mode, str(payload)],
            cwd=self.repo, capture_output=True, text=True,
        )

    def route(self, event):
        result = self.check(event)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_metadata_check_holds_the_exact_head_and_base(self):
        for changes in ({"title": {"from": "Old title"}}, {"body": {"from": None}}):
            with self.subTest(changes=changes):
                self.assertEqual(self.route(self.event(changes=changes)), {
                    "pr": 7, "repository_id": 12, "action": "edited",
                    "head": self.head, "base": {"ref": "main", "sha": self.base},
                    "route": "metadata-edit", "required_checks_verified": False,
                })

    def test_invalid_metadata_evidence_fails_the_same_check_as_pr_mode(self):
        for field, value, diagnostic in (
            ("body", self.citation("2" * 40), "PR description:1: cite the pinned"),
            ("title", "perf: claim faster compiler", "add a fenced dartc-benchmark"),
        ):
            event = self.event()
            event["pull_request"][field] = value
            for mode in ("pr", "pr-preview"):
                with self.subTest(field=field, mode=mode):
                    result = self.check(event, mode)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(diagnostic, result.stderr)
                    self.assertEqual(result.stdout, "")

    def test_retarget_requires_fresh_checks_and_reads_the_new_diff(self):
        event = self.event(changes={"base": {"ref": {"from": "main"}}})
        event["pull_request"]["base"]["ref"] = "release"
        # Even another branch at the same SHA is a different target.
        report = self.route(event)
        self.assertEqual(report["route"], "full-checks")
        self.assertEqual(report["base"], {"ref": "release", "sha": self.base})
        event["pull_request"]["base"]["sha"] = self.old_base
        result = self.check(event)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("inherited.md:1: cite the pinned", result.stderr)

    def test_new_head_and_ambiguous_edits_are_not_metadata_candidates(self):
        for event in (
            self.event(action="synchronize"),
            self.event(action="opened"),
            self.event(action="reopened"),
            self.event(changes={}),
            self.event(changes={"unknown": {"from": "value"}}),
            self.event(changes={"title": {"from": None}}),
            self.event(changes={"title": {}, "base": {}}),
        ):
            with self.subTest(event=event):
                self.assertEqual(self.route(event)["route"], "full-checks")

    def test_missing_identity_or_stale_checkout_fails(self):
        for field, value in (("head", self.base), ("base", "0" * 40)):
            event = self.event()
            event["pull_request"][field]["sha"] = value
            with self.subTest(field=field):
                result = self.check(event)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
        event = self.event()
        event["pull_request"]["base"]["repo"]["id"] = 17
        self.assertIn("Invalid pull request identity", self.check(event).stderr)

    def test_metadata_preview_cannot_supply_the_pending_or_failed_code_check(self):
        def job_names(path):
            return set(re.findall(r"^    name: (.*)$", path.read_text(), re.M))

        required = {"Dart code rules", "Verify native evidence"}
        production = job_names(WORKFLOWS / "pr-checks.yml")
        preview = job_names(WORKFLOWS / "pr-evidence-preview.yml")
        self.assertLessEqual(required, production)
        self.assertEqual(preview, {"Inspect PR evidence routing (preview)"})
        self.assertTrue(preview.isdisjoint(production))
        self.assertFalse(self.route(self.event())["required_checks_verified"])

    def test_native_gate_still_requires_an_observed_success(self):
        for result in ("", "pending", "failure", "cancelled", "skipped", "success"):
            with self.subTest(result=result):
                check = subprocess.run(
                    [sys.executable, "-B", str(ROOT / "tool/check_evidence.py"), "native", result],
                    cwd=self.repo, capture_output=True, text=True,
                )
                self.assertEqual(check.returncode == 0, result == "success")


if __name__ == "__main__":
    unittest.main()
