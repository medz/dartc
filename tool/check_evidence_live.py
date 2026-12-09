"""Check current pull request evidence without reporting code or native success."""

import argparse
import hashlib
from http.client import HTTPException
import json
import os
from pathlib import Path
import re
from subprocess import CalledProcessError
import sys
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, Request, build_opener

from check_evidence import COMMIT, check_pull_request, preview_pull_request


SCHEMA = "dartc-pr-evidence-v1"
ATTEMPTS = 3
READ_TIMEOUT = 8
MAX_RESPONSE = 1024 * 1024
REPOSITORY = re.compile(r"[A-Za-z0-9-]+/[A-Za-z0-9_.-]+")


class EvidenceError(Exception):
    """There is no verified evidence for the current revision."""


def snapshot(request):
    head, base = request["head"], request["base"]
    number, repository, head_repository = (
        request["number"], base["repo"]["id"], head["repo"]["id"]
    )
    title, body = request["title"], request["body"]
    if (
        request["state"] != "open"
        or any(type(value) is not int or value < 1 for value in (number, repository, head_repository))
        or not COMMIT.fullmatch(head["sha"])
        or not COMMIT.fullmatch(base["sha"])
        or not isinstance(base["ref"], str)
        or not base["ref"]
        or not isinstance(title, str)
        or (body is not None and not isinstance(body, str))
    ):
        raise EvidenceError("Invalid or closed pull request snapshot")
    return {
        "repository_id": repository,
        "pr": number,
        "head": {"repository_id": head_repository, "sha": head["sha"]},
        "base": {"ref": base["ref"], "sha": base["sha"]},
        "title": title,
        "body": "" if body is None else body,
    }


def fingerprint(state):
    data = json.dumps({"schema": SCHEMA, **state}, sort_keys=True, separators=(",", ":"))
    return "sha256:" + hashlib.sha256(data.encode("utf-8")).hexdigest()


def policy_fingerprint():
    paths = Path(__file__), Path(__file__).with_name("check_evidence.py")
    digests = [hashlib.sha256(path.read_bytes()).hexdigest() for path in paths]
    return "sha256:" + hashlib.sha256("".join(digests).encode("ascii")).hexdigest()


def code_identity(state):
    return tuple(state[key] for key in ("repository_id", "pr", "head", "base"))


def reconcile(event, read_current, validate=check_pull_request):
    """Use the current text on the event's verified code and diff only."""
    report = preview_pull_request(event)
    original = snapshot(event["pull_request"])
    identity = code_identity(original)

    def read():
        request = read_current()
        state = snapshot(request)
        if code_identity(state) != identity:
            raise EvidenceError("Pull request identity, head or base changed; use the current event")
        return request, state

    request, state = read()
    for _ in range(ATTEMPTS):
        failures = tuple(validate(request))
        next_request, next_state = read()
        if state == next_state:
            if failures:
                raise EvidenceError("\n".join(failures))
            return {
                **report,
                "head_repository_id": state["head"]["repository_id"],
                "metadata_fingerprint": fingerprint(state),
                "metadata_fingerprint_schema": SCHEMA,
                "validator_fingerprint": policy_fingerprint(),
                "metadata_matches_event": state == original,
                "live_evidence_verified": True,
            }
        request, state = next_request, next_state
    raise EvidenceError("Pull request evidence kept changing during validation")


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def get_pull_request(repository, number, token=None):
    """Read raw Markdown from the GitHub API without following redirects."""
    if not REPOSITORY.fullmatch(repository) or type(number) is not int or number < 1:
        raise EvidenceError("Invalid GitHub pull request path")
    headers = {
        "Accept": "application/vnd.github.raw+json",
        "Cache-Control": "no-cache",
        "User-Agent": "dartc-pr-evidence",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = Request(f"https://api.github.com/repos/{repository}/pulls/{number}", headers=headers)
    try:
        with build_opener(NoRedirect).open(request, timeout=READ_TIMEOUT) as response:
            if response.status != 200:
                raise EvidenceError(f"GitHub pull request read returned HTTP {response.status}")
            body = response.read(MAX_RESPONSE + 1)
    except HTTPError as error:
        raise EvidenceError(f"GitHub pull request read returned HTTP {error.code}") from error
    if len(body) > MAX_RESPONSE:
        raise EvidenceError("GitHub pull request response is too large")
    return json.loads(body)


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("event", help="GitHub pull_request event file")
    args = parser.parse_args(arguments)
    try:
        event = json.loads(Path(args.event).read_text(encoding="utf-8"))
        repository = os.environ["GITHUB_REPOSITORY"]
        if event["repository"]["full_name"] != repository:
            raise EvidenceError("Event repository does not match the workflow repository")
        result = reconcile(
            event, lambda: get_pull_request(repository, event["number"], os.getenv("GITHUB_TOKEN")),
        )
    except (
        EvidenceError, HTTPException, KeyError, OSError, TypeError, ValueError, CalledProcessError,
    ) as error:
        sys.exit(f"Could not verify current pull request evidence: {error}")
    run, attempt = os.getenv("GITHUB_RUN_ID"), os.getenv("GITHUB_RUN_ATTEMPT")
    if run is not None and attempt is not None:
        result["run_id"], result["run_attempt"] = run, attempt
    print(json.dumps(result))


if __name__ == "__main__":
    main()
