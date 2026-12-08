"""Regression tests for the self-host runner's analyzer preflight."""
import hashlib
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import measure


class PreparedAnalyzerTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.checkout = Path(tmp.name) / "tree"
        self.config = self.checkout / ".dart_tool/package_config.json"
        self.package = dict(name="analyzer", rootUri="patchwork/analyzer@14.7.0",
                            packageUri="lib/", languageVersion="3.13")
        self.source = self.config.parent / self.package["rootUri"] / "lib/sample.dart"
        self.source.parent.mkdir(parents=True)
        self.source.write_bytes(b"class Analyzer {}\n")
        self.write_config()

    def write_config(self):
        self.config.write_text(json.dumps(dict(configVersion=2, packages=[self.package])))

    def test_reused_checkout_rejects_a_changed_source_before_sampling(self):
        lock = self.checkout / "pubspec.lock"
        lock.write_text("analyzer: path\n")
        receipt = self.source.parents[1] / ".patchwork/applied.json"
        receipt.parent.mkdir()
        receipt.write_text('{"kind":"patchwork.applied"}')
        subprocess.run(["git", "init", "--quiet", self.checkout], check=True)
        (self.checkout / ".git/info/exclude").write_text(".dart_tool/\npubspec.lock\n")
        subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                        "commit", "--quiet", "--no-gpg-sign", "--allow-empty", "-m", "fixture"],
                       cwd=self.checkout, check=True)
        revision = measure.output(["git", "rev-parse", "HEAD"], self.checkout)
        clean = shutil.copytree(self.checkout, self.checkout.parent / "clean")
        expected = hashlib.sha256(b"lib/sample.dart\0" + hashlib.sha256(self.source.read_bytes()).digest())
        self.source.write_bytes(b"class DifferentAnalyzer {}\n")
        with patch.multiple(measure, REVISIONS={"release": revision, "main": revision},
                            PATCHED_LOCK=measure.digest(lock), PATCHED_ANALYZER=expected.hexdigest()):
            measure.check_analyzer(clean)
            for release, main in [(self.checkout, clean), (clean, self.checkout)]:
                work = self.checkout.parent / ("run-" + release.name)
                args = SimpleNamespace(work=work, release_tree=release, main_tree=main, profile=False, rounds=1)
                with self.subTest(release=release.name):
                    with self.assertRaisesRegex(ValueError, "wrong patched analyzer"):
                        measure.run(args)
                    self.assertFalse((work / "samples.jsonl").exists())

    def test_redirected_package_with_intact_patched_tree(self):
        for key, value in [("rootUri", "hosted/analyzer"), ("packageUri", "other/"), ("languageVersion", "2.19")]:
            with self.subTest(key=key), patch.dict(self.package, {key: value}):
                self.write_config()
                with self.assertRaisesRegex(ValueError, "wrong analyzer resolution"):
                    measure.check_analyzer(self.checkout)


if __name__ == "__main__":
    unittest.main()
