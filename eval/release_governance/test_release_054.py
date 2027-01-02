import json
import unittest

from review import CURRENT, HERE, check_05x, review


class Release054Test(unittest.TestCase):
    def setUp(self):
        self.results = json.loads((HERE / "rc054/results.json").read_bytes())
        self.checks = json.loads((HERE / "rc054/verification.json").read_bytes())

    def blockers(self):
        blockers = set()
        signals = {f"{name}/latency" for name, row in self.results["profiles"].items()
                   if "repeat" in row}
        check_05x(self.results, self.checks, blockers, signals, patch=True, patterns=True)
        return blockers

    def test_current_candidate_requires_exact_archive(self):
        result = review()
        self.assertEqual(result["release"], "v0.5.4")
        self.assertFalse(result["package_verified"])
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            review(package=CURRENT)

    def test_existing_rules_cannot_substitute_for_label_and_capture_checks(self):
        del self.checks["label_and_capture"]["balanced"]
        self.assertIn("label_and_capture", self.blockers())

    def test_changed_token_ids_or_offsets_block(self):
        self.checks["tokenizer"]["o200k_base"]["after"] = "0" * 64
        self.assertIn("tokenizer", self.blockers())

    def test_old_consumer_or_skipped_integration_tests_block(self):
        self.checks["consumers"]["1.17.3"]["tests"] = 2
        self.checks["ci_base"]["integration_passed"] -= 1
        self.assertTrue({"test_suite", "clean_consumer"} <= self.blockers())

    def test_opt_in_rules_must_not_change_default_redaction(self):
        self.results["profiles"]["fast"]["datasets"]["gretel"]["changed_documents"] += 1
        self.assertIn("fast/output", self.blockers())
