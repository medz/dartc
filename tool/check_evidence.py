"""Validate the compiler evidence attached to a pull request."""

import argparse
import json
import re
import subprocess
import sys
from functools import cache
from pathlib import Path


LANGUAGE = "third_party/language"
COMMIT = re.compile(r"[0-9a-f]{40}")
SPEC_LINK = re.compile(
    r"https://github\.com/dart-lang/language/(?:blob|tree)/"
    r"([^/\s]+)/([^\s#)>]+)(?:#([^\s)>]+))?"
)
LINES = re.compile(r"L([1-9]\d*)(?:-L([1-9]\d*))?")
OFFICIAL = re.compile(r"^// official:[ \t]*(.*)$")
REFERENCE = re.compile(
    r"(?:https://github\.com/[\w.-]+/[\w.-]+/(?:issues|pull|blob)/[^\s)]+"
    r"|(?:[\w.-]+/[\w.-]+)?#[1-9]\d*|(?:runtime|pkg|sdk)/[\w./-]+)"
)
BENCHMARK = re.compile(r"^```dartc-benchmark[ \t]*\n(.*?)^```[ \t]*$", re.M | re.S)
PERFORMANCE = re.compile(r"^perf(?:\([^\n()]+\))?!?:")


def git(*arguments, directory=None):
    return subprocess.check_output(
        ["git", *arguments], cwd=directory, text=True
    ).strip()


@cache
def spec_lines(revision, path):
    content = subprocess.check_output(
        ["git", "show", f"{revision}:{path}"], cwd=LANGUAGE, stderr=subprocess.PIPE
    )
    return len(content.splitlines())


def check_source(text, label, revision, *, fixture=False):
    for number, line in enumerate(text.splitlines(), 1):
        location = f"{label}:{number}"
        for link in SPEC_LINK.finditer(line):
            cited, path, anchor = link.groups()
            if path != "specification/dartLangSpec.tex" and not path.startswith("accepted/"):
                continue
            if cited != revision:
                yield f"{location}: cite the pinned Dart language revision {revision}"
                continue
            numbers = LINES.fullmatch(anchor or "")
            if not numbers:
                yield f"{location}: give the line or line range for {path}"
                continue
            start, end = (int(item) for item in (numbers[1], numbers[2] or numbers[1]))
            try:
                count = spec_lines(revision, path)
            except subprocess.CalledProcessError:
                yield f"{location}: {path} does not exist at the pinned language revision"
                continue
            if not start <= end <= count:
                yield f"{location}: {anchor} is outside {path}"
        official = OFFICIAL.fullmatch(line) if fixture else None
        if official:
            explanation = REFERENCE.sub("", official[1])
            explanation = re.sub(r"\bDart(?: SDK)?\s+\d+(?:\.\d+)*", "", explanation)
            if not REFERENCE.search(official[1]) or not any(x.isalpha() for x in explanation):
                yield f"{location}: explain the official SDK divergence and cite its issue or source"


def check_benchmarks(title, body):
    blocks = BENCHMARK.findall(body)
    if (PERFORMANCE.match(title) or "```dartc-benchmark" in body) and not blocks:
        yield "PR description: add a fenced dartc-benchmark JSON block"
    for block in blocks:
        try:
            evidence = json.loads(block)
        except ValueError:
            yield "PR description: dartc-benchmark must contain valid JSON"
            continue
        if not isinstance(evidence, dict):
            yield "PR description: dartc-benchmark must be a JSON object"
            continue
        for name in ("before", "after"):
            if not isinstance(evidence.get(name), str) or not COMMIT.fullmatch(evidence[name]):
                yield f"PR description: dartc-benchmark needs the full {name} revision"
        target = evidence.get("target")
        options = evidence.get("options")
        if not isinstance(target, str) or not target.strip():
            yield "PR description: dartc-benchmark needs one common target"
        if not isinstance(options, list) or not all(isinstance(option, str) for option in options):
            yield "PR description: dartc-benchmark needs a common options array, [] for defaults"


def preview_pull_request(event):
    """Describe the event's route, without treating it as a code receipt."""
    action, request = event["action"], event["pull_request"]
    number, repository = event["number"], event["repository"]["id"]
    head, base = request["head"], request["base"]
    if (
        action not in {"opened", "reopened", "synchronize", "edited"}
        or type(number) is not int
        or number < 1
        or request["number"] != number
        or type(repository) is not int
        or repository < 1
        or base["repo"]["id"] != repository
        or not COMMIT.fullmatch(head["sha"])
        or not COMMIT.fullmatch(base["sha"])
    ):
        raise ValueError("Invalid pull request identity")
    git("check-ref-format", "refs/heads/" + base["ref"])
    changes = event.get("changes")
    metadata = (
        action == "edited"
        and isinstance(changes, dict)
        and changes
        and changes.keys() <= {"title", "body"}
        and all(
            isinstance(change, dict)
            and change.keys() == {"from"}
            and (isinstance(change["from"], str) or (key == "body" and change["from"] is None))
            for key, change in changes.items()
        )
    )
    return {
        "pr": number,
        "repository_id": repository,
        "action": action,
        "head": head["sha"],
        "base": {"ref": base["ref"], "sha": base["sha"]},
        "route": "metadata-edit" if metadata else "full-checks",
        "required_checks_verified": False,
    }


def check_pull_request(request):
    head, base = request["head"]["sha"], request["base"]["sha"]
    if not COMMIT.fullmatch(head) or not COMMIT.fullmatch(base) or git("rev-parse", "HEAD") != head:
        yield "Evidence must be checked on the proposed pull request commit"
        return
    revision = git("rev-parse", f"HEAD:{LANGUAGE}")
    if git("rev-parse", "HEAD", directory=LANGUAGE) != revision:
        yield f"Check out the pinned Dart language revision {revision} in {LANGUAGE}"
        return
    body = request["body"] or ""
    yield from check_benchmarks(request["title"], body)
    yield from check_source(body, "PR description", revision)
    paths = git("diff", "--name-only", "--diff-filter=ACMR", "-z", f"{base}...{head}").split("\0")
    if LANGUAGE in paths:
        paths = git("ls-files", "-z").split("\0")
    for path in paths:
        if path.startswith("src/sdk/std/") or not path.endswith((".md", ".dart")):
            continue
        yield from check_source(
            Path(path).read_text(encoding="utf-8"), path, revision,
            fixture=path.startswith("test/programs/")
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("pr", "pr-preview", "native"))
    parser.add_argument("input", help="PR event file or native smoke job result")
    args = parser.parse_args()
    if args.mode == "native":
        if args.input != "success":
            sys.exit(f"Native SSA ownership and execution receipt missing ({args.input or 'no result'})")
        print("Verified the native SSA ownership and execution receipt.")
        return
    try:
        event = json.loads(Path(args.input).read_text(encoding="utf-8"))
        preview = preview_pull_request(event) if args.mode == "pr-preview" else None
        failures = list(check_pull_request(event["pull_request"]))
    except (KeyError, OSError, TypeError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Could not verify pull request evidence: {error}")
    for failure in failures:
        print(failure, file=sys.stderr)
    if failures:
        sys.exit(1)
    if preview is not None:
        print(json.dumps(preview))
    else:
        print("Verified the pull request compiler evidence.")


if __name__ == "__main__":
    main()
