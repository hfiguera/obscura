import json
import unittest

from review import (PREVIOUS_POSTAL, HERE, check_05x, check_postal_controls, check_workers, review)


class Release052Test(unittest.TestCase):
    def setUp(self):
        self.postal = json.loads((HERE.parent / "postal_location/detach/results.json").read_bytes())
        self.results = json.loads((HERE / "rc052/results.json").read_bytes())
        self.workers = json.loads((HERE / "rc052/worker-results.json").read_bytes())
        self.checks = json.loads((HERE / "rc052/verification.json").read_bytes())

    def test_postal_candidate(self):
        result = review(PREVIOUS_POSTAL)
        self.assertEqual(result["release"], "v0.5.2")
        self.assertFalse(result["package_verified"])
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            review(PREVIOUS_POSTAL, package=PREVIOUS_POSTAL)

    def test_output_drift_requires_review_even_if_the_totals_match(self):
        self.results["profiles"]["fast"]["datasets"]["gretel"]["prediction_changes"] += 1
        with self.assertRaisesRegex(ValueError, "Unreviewed postal deltas"):
            check_05x(self.results, self.checks, set(), set(), True, self.postal)

    def test_unrelated_profiles_and_negative_controls_remain_protected(self):
        self.results["profiles"]["accurate"]["datasets"]["gretel"]["changed_documents"] = 1
        self.results["profiles"]["efficient"]["controls"]["new_negative_hits"] = 1
        blockers = set()
        check_05x(self.results, self.checks, blockers, set(), True, self.postal)
        self.assertIn("accurate/output", blockers)
        self.assertIn("efficient/negative", blockers)

    def test_reader_values_outside_matches_block_release(self):
        self.checks["readers"]["after"]["outside_match"] = 1
        blockers = set()
        check_postal_controls(self.checks, blockers, set())
        self.assertIn("operator_isolation", blockers)

    def test_incomplete_warm_replication(self):
        self.workers["profiles"]["efficient"]["gretel"]["before"]["many"]["warm"]["means"].pop()
        with self.assertRaisesRegex(ValueError, "Invalid worker timings"):
            check_workers(self.workers, self.postal)

    def test_batch_output_mismatch(self):
        self.workers["profiles"]["fast"]["all"]["after"]["many_sha256"] = ""
        with self.assertRaisesRegex(ValueError, "Worker outputs changed"):
            check_workers(self.workers, self.postal)
