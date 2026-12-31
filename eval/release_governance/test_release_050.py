import hashlib
import json
import shutil
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from review import PREVIOUS_MINOR, HERE, paired_release, review


class Release050Test(unittest.TestCase):
    def setUp(self):
        self.record = json.loads(PREVIOUS_MINOR.read_bytes())

    def test_previous_minor_release_and_archive_pin(self):
        report = review(PREVIOUS_MINOR)
        self.assertEqual(report["release"], "v0.5.0")
        self.assertEqual(report["status"], "eligible")
        self.assertFalse(report["package_verified"])
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            review(PREVIOUS_MINOR, package=PREVIOUS_MINOR)
        del self.record["evidence"]["consumer.sh"]
        with self.assertRaisesRegex(ValueError, "Incomplete release evidence"):
            paired_release(self.record, None)

    def with_evidence(self, filename, path, value):
        # Re-pin a single change to exercise the policy independently of the digest.
        with TemporaryDirectory() as tmp:
            folder = Path(tmp) / "release_governance"
            for name in self.record["evidence"]:
                target = folder / "rc050" / name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(HERE / "rc050" / name, target)
            target = folder / "rc050" / filename
            data = json.loads(target.read_bytes())
            row = data
            for key in path[:-1]:
                row = row[key]
            row[path[-1]] = value
            target.write_text(json.dumps(data))
            self.record["evidence"][filename] = hashlib.sha256(target.read_bytes()).hexdigest()
            with patch("review.HERE", folder):
                return paired_release(self.record, None)

    def test_valid_calls_cannot_change_in_the_frozen_replay(self):
        for path, expected in [
            (("omitted_profile", "changed_documents"), "default/output"),
            (("profiles", "balanced", "controls", "changed_documents"), "balanced/output"),
            (("profiles", "accurate", "lost_bytes"), "accurate/loss"),
        ]:
            with self.subTest(path=path):
                report = self.with_evidence("results.json", path, 1)
                self.assertIn(expected, report["findings"]["block"])

    def test_missing_or_failing_checks_block_release(self):
        for path, value, expected in [
            (("consumers", "1.17.3", "cli"), False, "clean_consumer"),
            (("migration", "matching_outputs"), 7, "migration_guidance"),
            (("optional_checks",), [], "test_suite"),
            (("privacy", "efficient", "holdout_regressions"), 1, "privacy/efficient"),
        ]:
            with self.subTest(path=path):
                report = self.with_evidence("verification.json", path, value)
                self.assertEqual(report["status"], "blocked")
                self.assertIn(expected, report["findings"]["block"])

    def test_repeat_threshold_uses_unrounded_medians(self):
        results = json.loads((HERE / "rc050/results.json").read_bytes())
        timing = results["profiles"]["fast"]["timing"]
        timing["before"]["p95"] = [100000, 100000]
        timing["after"]["p95"] = [110000, 110000]
        timing["p95_change_percent"] = 10.0
        path = ("profiles", "fast", "timing")
        self.assertEqual(self.with_evidence("results.json", path, timing)["status"], "eligible")

        # A one-microsecond increase still displays as 10.00%.
        timing["after"]["p95"] = [110001, 110001]
        with self.assertRaisesRegex(ValueError, "latency repeat"):
            self.with_evidence("results.json", path, timing)

    def test_other_corpora_and_backends_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "inputs changed"):
            self.with_evidence("results.json", ("inputs", "controls"), "other")
        with self.assertRaisesRegex(ValueError, "environment changed"):
            self.with_evidence("results.json", ("profiles", "balanced", "timing", "backend"), "cpu")
