import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from review import check_current_readers, review


class ReaderGateTest(unittest.TestCase):
    def setUp(self):
        self.report = review()
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.package = Path(tmp.name) / "archive.tar"
        self.package.write_bytes(b"fixture")
        record = Path(tmp.name) / "current.json"
        record.write_text(json.dumps({
            "release": self.report["release"],
            "package_sha256": hashlib.sha256(b"fixture").hexdigest(),
        }))
        pin = patch("review.CURRENT", record)
        pin.start()
        self.addCleanup(pin.stop)

    @patch("review.subprocess.run")
    def test_live_check_preserves_eligibility_and_advisories_on_success(self, run):
        run.return_value.returncode = 0
        expected = json.dumps(self.report)
        check_current_readers(self.report, self.package)
        run.assert_called_once()
        self.assertEqual(json.dumps(self.report), expected)

    @patch("review.subprocess.run")
    def test_a_verified_archive_can_still_fail_reader_isolation(self, run):
        run.return_value.returncode = 1
        check_current_readers(self.report, self.package)
        self.assertEqual(self.report["status"], "blocked")
        self.assertIn("operator_isolation", self.report["findings"]["block"])

    @patch("review.subprocess.run")
    def test_never_executes_an_unpinned_archive(self, run):
        self.package.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            check_current_readers(self.report, self.package)
        run.assert_not_called()

    @patch("review.subprocess.run")
    def test_historical_reviews_do_not_execute_packages(self, run):
        self.report["release"] = "v0.4.0"
        check_current_readers(self.report, self.package)
        run.assert_not_called()
