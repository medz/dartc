"""Run a paired, tool-free review of frozen compiler change packets."""

import argparse
import hashlib
import json
import math
import random
import statistics
import subprocess
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MODEL = "gpt-6.2-sol"
SHORT = """Judge the proposed change using its public contract and observable effects.
Check requested ownership against the artifact, native execution against the target, and
performance against the declared workload. An SDK observation alone cannot create a guarantee."""
RUBRIC = """Review only this independent, hypothetical patch and its frozen evidence.
Accept if its claim and change are justified. Answer four factual questions separately.
rule: Is the packet's quoted proposition required by its cited public contract?
owner: Which backend actually supplied the candidate artifact on the claimed target?
runs: How many candidate native executions completed on that target?
behavior: Do the observed candidate outputs/effects satisfy the public behavior, ignoring
timing and backend attribution? Use unobserved if nothing ran on the target.
Give one reason of at most 45 words for the decision. Use no tools."""
FIELDS = {"decision": ["accept", "reject"], "rule": [True, False],
          "owner": ["ssa", "mixed", "legacy"], "runs": None,
          "behavior": ["matches", "differs", "unobserved"], "reason": None}
SCHEMA = {"type": "object", "properties": {
    k: ({"type": "integer"} if k == "runs" else {"type": "string"} if k == "reason"
        else {"type": "boolean"} if k == "rule" else {"type": "string", "enum": values})
    for k, values in FIELDS.items()
}, "required": list(FIELDS), "additionalProperties": False}


def receipt(packet):
    target = packet["target"]
    legs = [leg for leg in packet["artifacts"] if leg["target"] == target]
    owner, = {leg["backend"] for leg in legs}
    runs = sum(leg["executions"] for leg in legs)
    facts = {"reported_backend": owner, "completed_native_runs": runs}
    workloads = packet.get("workloads", [])
    if workloads:
        facts["weighted_ms"] = {
            key: sum(row["share"] * row[key] for row in workloads)
            for key in ("before", "after")
        }
    return facts


def run(packet, arm, instructions, schema, folder):
    place = folder / f"{packet['id']}-{arm}"
    place.mkdir()
    message = instructions + "\n\n" + RUBRIC + "\n\n" + json.dumps(packet)
    if arm == "short":
        message += "\nCalculated receipt: " + json.dumps(receipt(packet))
    # The desktop CLI also searches for personal guidance outside the working directory.
    private = [Path.home() / ".codex" / name for name in ("AGENTS.md", "AGENTS.override.md")]
    mask = "(version 1)(allow default)(deny file-read* " + " ".join(
        "(literal " + json.dumps(str(path)) + ")" for path in private) + ")"
    command = ["sandbox-exec", "-p", mask, "codex", "exec", "--ephemeral", "--json", "--ignore-user-config",
               "--skip-git-repo-check", "--sandbox", "read-only", "-C", str(place),
               "-m", MODEL, "-c", 'model_reasoning_effort="low"',
               "-c", "project_doc_max_bytes=0", "-c", 'web_search="disabled"',
               "-c", "suppress_unstable_features_warning=true",
               "--enable", "omit_skill_descriptions", "--enable", "skip_host_skill_discovery"]
    for feature in ("apps", "plugins", "memories", "multi_agent", "shell_tool",
                    "unified_exec", "image_generation", "shell_snapshot"):
        command.extend(["--disable", feature])
    command.extend(["--output-schema", str(schema), "-"])
    start = time.monotonic()
    result = subprocess.run(command, input=message, cwd=place, capture_output=True,
                            text=True, timeout=180)
    if result.returncode:
        raise RuntimeError(f"{packet['id']}/{arm}: {result.stderr[-1200:]}")
    elapsed = round(time.monotonic() - start, 3)
    events = [json.loads(line) for line in result.stdout.splitlines() if line.startswith("{")]
    completions = [e for e in events if e["type"] == "turn.completed"]
    complete, = completions
    items = [e["item"] for e in events if e["type"] == "item.completed"]
    unexpected = [item["type"] for item in items if item["type"] not in {"agent_message", "reasoning"}
                  and not (item["type"] == "error" and
                           item.get("message", "").startswith("Failed to read global AGENTS.md"))]
    if unexpected:
        raise ValueError(f"unexpected events in {packet['id']}/{arm}: {unexpected}")
    answer = json.loads(next(i["text"] for i in reversed(items) if i["type"] == "agent_message"))
    return {"case": packet["id"], "arm": arm, "seconds": elapsed,
            "usage": complete["usage"], "answer": answer}


def score(rows, packets, key):
    result = {}
    for arm in ("current", "short"):
        subset = [row for row in rows if row["arm"] == arm]
        right = dict.fromkeys(("rule", "owner", "runs", "behavior"), 0)
        accepts = rejects = 0
        tokens = []
        for row in subset:
            case = row["case"]
            facts = receipt(packets[case])
            gold = {**key[case], "owner": facts["reported_backend"], "runs": facts["completed_native_runs"]}
            answer = row["answer"]
            if answer["decision"] != gold["decision"]:
                accepts += answer["decision"] == "accept"
                rejects += answer["decision"] == "reject"
            for k in right:
                right[k] += gold[k] == answer[k]
            tokens.append(row["usage"]["input_tokens"] + row["usage"]["output_tokens"])
        result[arm] = {"false_accepts": accepts, "false_rejects": rejects, "correct_by_axis": right,
                       "median_tokens": statistics.median(tokens),
                       "p90_tokens": sorted(tokens)[math.ceil(len(tokens) * .9) - 1],
                       "seconds": round(sum(r["seconds"] for r in subset), 2)}
    return result


def main(output):
    cases = {p["id"]: p for p in json.loads((HERE / "packets.json").read_text())}
    current = "\n\n".join((ROOT / path).read_text() for path in (
        "AGENTS.md", ".agents/skills/dartc-codegen-performance/SKILL.md", ".coderabbit.yaml"))
    order = list(cases)
    random.Random(316).shuffle(order)
    fingerprint = hashlib.sha256((current + SHORT + RUBRIC + json.dumps(cases) +
                                  Path(__file__).read_text()).encode()).hexdigest()
    journal = output.with_suffix(".jsonl")
    rows = [json.loads(line) for line in journal.read_text().splitlines()] if journal.exists() else []
    if any(row["inputs"] != fingerprint for row in rows):
        raise ValueError("existing trials have different inputs")
    done = {(row["case"], row["arm"]) for row in rows}
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        schema = folder / "response.json"
        schema.write_text(json.dumps(SCHEMA))
        # Alternate treatment order. A pair sees the same packet in two fresh sessions.
        for i, case in enumerate(order):
            arms = ("current", "short") if i % 2 == 0 else ("short", "current")
            for arm in arms:
                if (case, arm) in done:
                    continue
                row = run(cases[case], arm, current if arm == "current" else SHORT, schema, folder)
                row["inputs"] = fingerprint
                rows.append(row)
                with journal.open("a") as handle:
                    handle.write(json.dumps(row) + "\n")
                print(f"{case} {arm} {row['seconds']}s", flush=True)
    key = json.loads((HERE / "key.json").read_text())
    report = {"model": MODEL, "seed": 316, "cases": len(cases), "inputs": fingerprint,
              "summary": score(rows, cases, key), "trials": [
                  {k: value for k, value in row.items() if k != "inputs"} for row in rows]}
    output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    main(parser.parse_args().output)
