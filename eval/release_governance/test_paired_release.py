import hashlib
import json
import shutil
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from review import PREVIOUS_PAIRED, HERE, paired_release, review


class PairedReleaseTest(unittest.TestCase):
    def setUp(self):
        self.record = json.loads(PREVIOUS_PAIRED.read_bytes())

    def test_documented_minor_release_keeps_the_latency_advisory(self):
        report = review(PREVIOUS_PAIRED)
        self.assertEqual(report["status"], "eligible")
        self.assertEqual(report["findings"], {"block": [], "advisory": ["fast-latency"]})
        self.assertFalse(report["package_verified"])

    def test_migration_guidance_and_other_mandatory_checks_cannot_be_skipped(self):
        checks = self.record["required_checks"]
        self.assertIn("migration_guidance", checks)
        for key in list(checks):
            with self.subTest(key=key):
                checks[key] = "fail"
                report = paired_release(self.record, None)
                self.assertEqual(report["status"], "blocked")
                self.assertIn(key, report["findings"]["block"])
                del checks[key]
                with self.assertRaisesRegex(ValueError, "required check"):
                    paired_release(self.record, None)
                checks[key] = "pass"

    def test_wrong_revision_missing_evidence_and_different_package_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "Revision mismatch"):
            paired_release({**self.record, "candidate": "f" * 40}, None)
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            paired_release(self.record, PREVIOUS_PAIRED)
        del self.record["evidence"]["results.json"]
        with self.assertRaisesRegex(ValueError, "Incomplete release evidence"):
            paired_release(self.record, None)

    def test_pinned_losses_cannot_be_waived_by_the_decision_record(self):
        with TemporaryDirectory() as tmp:
            folder = Path(tmp) / "rc040"
            shutil.copytree(HERE / "rc040", folder)
            path = folder / "results.json"
            results = json.loads(path.read_bytes())
            results["profiles"]["balanced"]["lost_bytes"] = 1
            path.write_text(json.dumps(results))
            with patch("review.HERE", Path(tmp)):
                with self.assertRaisesRegex(ValueError, "Evidence changed"):
                    paired_release(self.record, None)
                self.record["evidence"][path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
                report = paired_release(self.record, None)
                self.assertIn("balanced/loss", report["findings"]["block"])
                del results["profiles"]["efficient"]
                path.write_text(json.dumps(results))
                self.record["evidence"][path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
                with self.assertRaisesRegex(ValueError, "Incomplete profile"):
                    paired_release(self.record, None)
