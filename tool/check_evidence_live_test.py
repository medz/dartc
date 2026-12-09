import contextlib
import copy
import io
import json
from pathlib import Path
import tempfile
import unittest
from urllib.error import HTTPError
from unittest.mock import patch

from check_evidence import check_benchmarks
import check_evidence_live as live


HEAD, BASE = "1" * 40, "2" * 40
REPOSITORY = "medz/dartc"
TITLE = "perf: measure an equivalent workload"
VALID = '```dartc-benchmark\n' + json.dumps({
    "before": BASE, "after": HEAD, "target": "macos-arm64", "options": [],
}) + '\n```'
INVALID = "```dartc-benchmark\nnot JSON\n```"


def request(body=VALID, title=TITLE):
    return {
        "number": 7, "state": "open", "title": title, "body": body,
        "head": {"repo": {"id": 17}, "sha": HEAD},
        "base": {"repo": {"id": 12}, "ref": "main", "sha": BASE},
    }


def event(body=VALID, changes=None):
    return {
        "action": "edited", "number": 7, "repository": {"id": 12, "full_name": REPOSITORY},
        "changes": {"body": {"from": None}} if changes is None else changes,
        "pull_request": request(body),
    }


def validate(request):
    return check_benchmarks(request["title"], request["body"] or "")


class LiveEvidenceTest(unittest.TestCase):
    def cli(self, payload, reads, validates=None):
        stdout, stderr = io.StringIO(), io.StringIO()
        validations = [] if validates is None else validates

        def validator(request):
            validations.append(request["body"])
            return validate(request)

        def reconcile(event, read):
            return real_reconcile(event, read, validator)

        real_reconcile = live.reconcile
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "event.json"
            path.write_text(json.dumps(payload), encoding="utf-8")
            with (
                patch.dict("os.environ", {"GITHUB_REPOSITORY": REPOSITORY}),
                patch.object(live, "get_pull_request", side_effect=reads) as fetch,
                patch.object(live, "reconcile", side_effect=reconcile),
                contextlib.redirect_stdout(stdout),
                contextlib.redirect_stderr(stderr),
            ):
                try:
                    live.main([str(path)])
                except SystemExit as error:
                    return error.code, stdout.getvalue(), fetch.call_count
        self.assertEqual(stderr.getvalue(), "")
        return 0, json.loads(stdout.getvalue()), fetch.call_count

    def test_event_valid_current_invalid_fails_without_a_receipt(self):
        code, output, count = self.cli(event(), [request(INVALID), request(INVALID)])
        self.assertIn("dartc-benchmark must contain valid JSON", code)
        self.assertEqual((output, count), ("", 2))

    def test_event_invalid_current_repaired_receipt_names_the_actual_content(self):
        code, report, count = self.cli(event(INVALID), [request(), request()])
        self.assertEqual((code, count), (0, 2))
        self.assertEqual(report["metadata_fingerprint"], live.fingerprint(live.snapshot(request())))
        self.assertFalse(report["metadata_matches_event"])
        self.assertFalse(report["required_checks_verified"])
        self.assertTrue(report["live_evidence_verified"])
        self.assertEqual(report["route"], "metadata-edit")
        self.assertRegex(report["validator_fingerprint"], r"^sha256:[0-9a-f]{64}$")
        self.assertNotIn("body", report)
        self.assertNotIn("title", report)

    def test_both_edit_directions_between_reads_revalidate(self):
        for before, after in ((VALID, INVALID), (INVALID, VALID)):
            with self.subTest(after=after):
                validations = []
                code, result, count = self.cli(
                    event(before), [request(before), request(after), request(after)], validations,
                )
                self.assertEqual((validations, count), ([before, after], 3))
                if after == INVALID:
                    self.assertNotEqual(code, 0)
                    self.assertEqual(result, "")
                else:
                    self.assertEqual(code, 0)
                    self.assertEqual(
                        result["metadata_fingerprint"], live.fingerprint(live.snapshot(request())),
                    )

    def test_nonconverging_edits_are_bounded(self):
        reads = [request(body) for body in (VALID, INVALID, VALID, INVALID)]
        code, output, count = self.cli(event(), reads)
        self.assertIn("kept changing", code)
        self.assertEqual((output, count), ("", live.ATTEMPTS + 1))

    def test_changed_identity_blocks_at_start_or_after_validation(self):
        for key, field, value in (
            ("head", "sha", BASE), ("head", "repo", {"id": 18}),
            ("base", "ref", "release"), ("base", "sha", HEAD),
            ("base", "repo", {"id": 13}),
        ):
            changed = request()
            changed[key][field] = value
            for reads in ([changed], [request(), changed]):
                with self.subTest(key=key, field=field, during=len(reads) > 1):
                    code, output, count = self.cli(event(), reads)
                    self.assertIn("identity, head or base changed", code)
                    self.assertEqual((output, count), ("", len(reads)))

    def test_current_retarget_remains_full_and_is_not_native_success(self):
        payload = event(changes={"base": {"ref": {"from": "main"}}})
        payload["pull_request"]["base"]["ref"] = "release"
        current = payload["pull_request"]
        code, report, count = self.cli(payload, [current, current])
        self.assertEqual((code, count, report["route"]), (0, 2, "full-checks"))
        self.assertFalse(report["required_checks_verified"])

    def test_timeout_and_invalid_snapshot_never_pass(self):
        missing = request()
        del missing["body"]
        closed = {**request(), "state": "closed"}
        for failed in (
            TimeoutError("timed out"), {"state": "open"}, request(body=3), missing, closed,
        ):
            with self.subTest(failed=failed):
                code, output, count = self.cli(event(), [request(), failed])
                self.assertNotEqual(code, 0)
                self.assertEqual((output, count), ("", 2))

    def test_exact_title_raw_body_and_code_identity_are_fingerprinted(self):
        raw = "alpha é\r\n  beta\n"
        baseline = request(raw)
        for key, value in (("title", TITLE + " "), ("body", raw.rstrip())):
            changed = copy.deepcopy(baseline)
            changed[key] = value
            self.assertNotEqual(
                live.fingerprint(live.snapshot(baseline)), live.fingerprint(live.snapshot(changed)),
            )
        self.assertEqual(live.snapshot(request(None)), live.snapshot(request("")))
        changed = copy.deepcopy(baseline)
        changed["head"]["repo"]["id"] = 18
        self.assertNotEqual(
            live.fingerprint(live.snapshot(baseline)), live.fingerprint(live.snapshot(changed)),
        )

    def test_api_get_requires_success_and_does_not_follow_redirects(self):
        url = "https://api.github.com/repos/medz/dartc/pulls/7"
        with patch.object(live, "build_opener") as create:
            opener = create.return_value
            response = opener.open.return_value.__enter__.return_value
            response.status = 200
            response.read.return_value = json.dumps(request()).encode("utf-8")
            self.assertEqual(live.get_pull_request(REPOSITORY, 7), request())
            create.assert_called_once_with(live.NoRedirect)
            api_request = opener.open.call_args.args[0]
            self.assertEqual((api_request.get_method(), api_request.full_url), ("GET", url))
            self.assertEqual(opener.open.call_args.kwargs["timeout"], live.READ_TIMEOUT)
            self.assertEqual(api_request.get_header("Accept"), "application/vnd.github.raw+json")
            opener.open.side_effect = HTTPError(url, 302, "Found", {"Location": "/elsewhere"}, None)
            with self.assertRaisesRegex(live.EvidenceError, "HTTP 302"):
                live.get_pull_request(REPOSITORY, 7)
            self.assertEqual(opener.open.call_count, 2)
        self.assertIsNone(live.NoRedirect().redirect_request(None, None, 302, "", {}, url))
