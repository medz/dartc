"""The archive must account for every PC, even with gaps between saved ranges."""
import gzip
import hashlib
import json
import struct
import tempfile
import unittest
from pathlib import Path

from profile_report import OUTSIDE, report


class ProfileReportTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)

    def archive(self, *ips):
        meta = dict(samples=len(ips))
        for name, key, data in [("pcs.bin.gz", "raw_pc_sha256", struct.pack(f"<{len(ips)}Q", *ips)),
                                ("sampled-symbols.tsv.gz", "symbol_ranges_sha256", b"2\t4\t.allocate\n8\tend\tlast\n")]:
            (self.path / name).write_bytes(gzip.compress(data))
            meta[key] = hashlib.sha256(data).hexdigest()
        (self.path / "profile-meta.json").write_text(json.dumps(meta))

    def test_boundaries_and_outside(self):
        self.archive(2, 3, 8, OUTSIDE)
        result = report(self.path)
        self.assertEqual(result['functions'], [('.allocate', 2), ('last', 1), ('[outside compiler executable]', 1)])
        self.assertEqual(result['selected_families'], {'heap allocation and collection': 2, 'other symbols': 1,
                                                      'outside executable': 1})

    def test_does_not_charge_a_gap_to_the_preceding_function(self):
        self.archive(4)
        with self.assertRaisesRegex(ValueError, 'no symbol range'):
            report(self.path)

    def test_checks_both_inputs(self):
        for name in ('pcs.bin.gz', 'sampled-symbols.tsv.gz'):
            with self.subTest(name=name):
                self.archive(2)
                (self.path / name).write_bytes(gzip.compress(b'changed'))
                with self.assertRaisesRegex(ValueError, 'wrong SHA-256'):
                    report(self.path)
