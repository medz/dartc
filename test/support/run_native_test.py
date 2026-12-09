import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path


class NativeSupervisorTest(unittest.TestCase):
    def run_native(self, *command, seconds=1, input=b""):
        supervisor = Path(__file__).with_name("run_native.py")
        return json.loads(subprocess.check_output(
            [sys.executable, supervisor, "--seconds", str(seconds), "--", *command],
            input=input, timeout=6,
        ))

    def test_startup_and_stdin_are_bounded(self):
        result = self.run_native("/nonexistent/dartc-test")
        self.assertIn("startup failed", result["failure"])
        self.assertIn("Rerun:", result["failure"])
        result = self.run_native("/bin/sleep", "30", seconds=0.2, input=b"x" * 131072)
        self.assertIn("running or sending stdin", result["failure"])

    def test_an_exited_parent_cannot_leave_a_descendant_running(self):
        with tempfile.TemporaryDirectory() as directory:
            heartbeat = Path(directory) / "heartbeat"
            result = self.run_native(
                "/bin/sh", "-c",
                '(i=0; while [ "$i" -lt 50 ]; do printf x >> "$1"; sleep 0.05; i=$((i + 1)); done) &',
                "fixture", heartbeat, seconds=0.5,
            )
            self.assertIn("draining descendants", result["failure"])
            before = heartbeat.read_bytes()
            self.assertTrue(before)
            time.sleep(0.2)
            self.assertEqual(heartbeat.read_bytes(), before)
