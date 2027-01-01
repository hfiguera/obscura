import json
import unittest

from review import PREVIOUS_CUSTOM, HERE, check_05x, review


class Release053Test(unittest.TestCase):
    def setUp(self):
        self.results = json.loads((HERE / "rc053/results.json").read_bytes())
        self.checks = json.loads((HERE / "rc053/verification.json").read_bytes())

    def blockers(self):
        blockers, signals = set(), set()
        for name, row in self.results["profiles"].items():
            if "repeat" in row:
                signals.add(f"{name}/latency")
        check_05x(self.results, self.checks, blockers, signals, patch=True, custom=True)
        return blockers

    def test_custom_candidate(self):
        result = review(PREVIOUS_CUSTOM)
        self.assertEqual(result["release"], "v0.5.3")
        self.assertFalse(result["package_verified"])
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            review(PREVIOUS_CUSTOM, package=PREVIOUS_CUSTOM)

    def test_split_drift_blocks_even_if_aggregate_counts_match(self):
        self.results["profiles"]["efficient"]["datasets"]["gretel"]["changed_documents"] += 1
        self.assertIn("efficient/output", self.blockers())

    def test_custom_rule_must_run_on_every_profile(self):
        self.checks["custom_recognizers"]["accurate"] = "fail"
        self.assertIn("custom_recognizers", self.blockers())

    def test_missing_native_or_consumer_checks_block(self):
        self.checks["ci_base"]["spacy_and_custom_passed"] -= 1
        self.checks["consumers"]["1.17.3"]["tests"] -= 1
        self.assertTrue({"test_suite", "clean_consumer"} <= self.blockers())

    def test_control_or_reader_changes_block(self):
        self.checks["postal_controls"]["before"]["fast"]["positive"]["any_replacement"] -= 1
        self.checks["readers"]["after"]["outside_match"] += 1
        self.assertTrue({"postal_controls", "operator_isolation"} <= self.blockers())
