"""Bound one native command and its process group."""

import argparse
import base64
import json
import os
import shlex
import signal
import subprocess
import time


def kill_group(pid):
    try:
        os.killpg(pid, signal.SIGKILL)
        return True
    except ProcessLookupError:
        return False


def invoke(seconds, command, environment):
    started = time.monotonic()
    try:
        child = subprocess.Popen(
            command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            start_new_session=True, env={**os.environ, **environment},
        )
    except OSError as error:
        raise RuntimeError(f"startup failed: {error}") from error
    try:
        output, errors = child.communicate(timeout=seconds - (time.monotonic() - started))
    except subprocess.TimeoutExpired as error:
        stage = "draining descendants" if child.poll() is not None else "running or sending stdin"
        raise RuntimeError(f"{stage} exceeded {seconds}s") from error
    finally:
        survivors = kill_group(child.pid)
        child.wait(timeout=2)
    if survivors:
        raise RuntimeError("cleanup found a surviving descendant")
    return child.returncode, output, errors


def main(args):
    command = args.command
    try:
        code, output, errors = invoke(args.seconds, command, args.environment)
        if command[0] == "docker":
            detail = errors.decode("utf-8", "replace").strip()
            if code == 125 and b"is not mounted:" in errors:
                raise RuntimeError(f"startup failed: {detail}")
            if code == 125 and b"Native test cleanup found a surviving descendant" in errors:
                raise RuntimeError(detail)
            if b"timeout: sending signal " in errors:
                raise RuntimeError(f"running or sending stdin timed out: {detail}")
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        failure = str(error)
        if args.remove_container:
            try:
                subprocess.run(
                    ["docker", "rm", "-f", args.remove_container],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3,
                )
            except subprocess.TimeoutExpired:
                failure += "\nContainer removal exceeded 3s."
        rerun = command
        if args.environment:
            rerun = ["env", *(f"{k}={v}" for k, v in args.environment.items()), *command]
        print(json.dumps({
            "failure": f"{failure}\nRerun: cd {shlex.quote(os.getcwd())} && {shlex.join(rerun)}",
        }))
        return
    print(json.dumps({
        "code": code,
        "output": base64.b64encode(output).decode("ascii"),
        "errors": base64.b64encode(errors).decode("ascii"),
    }))


if __name__ == "__main__":
    def interrupted(signum, frame):
        raise RuntimeError("native test supervisor interrupted")

    signal.signal(signal.SIGTERM, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=float, required=True)
    parser.add_argument("--remove-container")
    # macOS may remove loader variables before the supervisor starts.
    parser.add_argument("--environment", type=json.loads, default={})
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if args.command[0] == "--":
        args.command = args.command[1:]
    main(args)
