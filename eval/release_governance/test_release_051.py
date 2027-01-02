import json
import unittest

from review import PREVIOUS_PATCH, HERE, check_05x, check_patch, paired_release, review


class Release051Test(unittest.TestCase):
    def setUp(self):
        self.results = json.loads((HERE / "rc051/results.json").read_bytes())
        self.fast = self.results["profiles"]["fast"]
        self.checks = json.loads((HERE / "rc051/verification.json").read_bytes())

    def test_candidate_and_package_pin(self):
        report = review(PREVIOUS_PATCH)
        self.assertEqual(report["release"], "v0.5.1")
        self.assertEqual(report["status"], "eligible")
        self.assertFalse(report["package_verified"])
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            review(PREVIOUS_PATCH, package=PREVIOUS_PATCH)

    def test_frozen_benchmarks_still_require_the_recorded_hashes(self):
        for name in ("../../person_names/run.exs", "../../redaction_coverage/performance.exs"):
            with self.subTest(name=name):
                record = json.loads(PREVIOUS_PATCH.read_bytes())
                record["evidence"][name] = "0" * 64
                with self.assertRaisesRegex(ValueError, "Evidence changed"):
                    paired_release(record, None)

    def test_loss_on_one_split_blocks_even_if_totals_improve(self):
        self.fast["datasets"]["gretel"]["lost_bytes"] = 1
        blockers, signals = set(), set()
        check_patch(self.results, blockers, signals)
        self.assertIn("fast/loss", blockers)
        self.assertIn("fast/outside", signals)

    def test_default_parity_includes_gretel_on_both_sides(self):
        self.results["default_matches_fast"]["before"].remove("gretel")
        with self.assertRaisesRegex(ValueError, "default parity"):
            check_patch(self.results, set(), set())

    def test_missing_split_and_inconsistent_totals_are_rejected(self):
        self.fast["all"]["after"]["full"] -= 1
        with self.assertRaisesRegex(ValueError, "split totals"):
            check_patch(self.results, set(), set())
        del self.fast["datasets"]["gretel"]
        with self.assertRaisesRegex(ValueError, "Incomplete split"):
            check_patch(self.results, set(), set())

    def test_accurate_alert_requires_another_pair_in_each_order(self):
        del self.results["profiles"]["accurate"]["confirm"]
        with self.assertRaisesRegex(ValueError, "Accurate follow-up"):
            check_05x(self.results, self.checks, set(), set(), True)

    def test_mismatched_timing_and_changed_inputs_are_rejected(self):
        self.fast["timing"]["datasets"]["gretel"]["after"]["p95"] = []
        with self.assertRaisesRegex(ValueError, "split latency"):
            check_patch(self.results, set(), set())
        self.results["inputs"]["gretel"] = "different"
        with self.assertRaisesRegex(ValueError, "inputs changed"):
            check_05x(self.results, self.checks, set(), set(), True)
