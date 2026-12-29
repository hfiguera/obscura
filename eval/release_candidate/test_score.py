import unittest

from prepare import annotate, normalized
from score import compare


class ReleaseTest(unittest.TestCase):
    def test_offsets_and_unmapped_labels(self):
        text = "📧 Zoë West 12 12"
        entities = [{"entity": "Zoë", "types": ["first_name"]},
                    {"entity": "West", "types": ["last_name"]},
                    {"entity": "12", "types": ["employee_id"]}]
        spans = annotate({"text": text, "entities": repr(entities)})
        self.assertEqual(spans, [["person", 5, 14], ["other", 15, 17], ["other", 18, 20]])
        self.assertIsNone(annotate({"text": "Zoë West 123", "entities": repr(entities)}))
        self.assertEqual(normalized(" Ｚoë\nWest "), normalized("Zoe\u0308 WEST"))

    def test_more_protected_bytes_do_not_cancel_a_loss(self):
        rows = [("ABCD", [["other", 0, 4]]), ("EF", [["person", 0, 2]])]
        before = [([], [[0, 1]]), ([], [])]
        after = [([], [[1, 3], [2, 4]]), ([["person", 0, 2]], [[0, 2]])]
        report = compare(rows, before, after)
        self.assertEqual(report["newly_protected"], 5)
        self.assertEqual(report["newly_exposed"], 1)
        self.assertEqual(report["annotations_with_losses"], {"other": 1})
        self.assertFalse(report["checks"]["no_losses"])

    def test_strict_matches_and_coverage_are_independent(self):
        rows = [("ABCD", [["person", 0, 2], ["location", 1, 3]])]
        old = [([["person", 0, 2]], [[0, 2]])]
        new = [([["person", 0, 2], ["person", 0, 2], ["phone", 1, 3]], [[0, 1], [1, 4]])]
        report = compare(rows, old, new)
        self.assertEqual(report["main"]["precision"], 1 / 3)
        self.assertEqual(report["main"]["recall"], 0.5)
        self.assertEqual(report["main"]["full"], 2)
        self.assertEqual(report["main"]["outside"], 1)
        self.assertFalse(report["checks"]["outside"])
        self.assertFalse(report["checks"]["precision"])

    def test_one_percentage_point_is_an_inclusive_budget(self):
        rows = [("X" * 100, [["person", 0, 3]])]
        old = [([], [[0, 3]])]
        at_limit = compare(rows, old, [([], [[0, 4]])])
        over_limit = compare(rows, old, [([], [[0, 5]])])
        self.assertTrue(at_limit["checks"]["outside"])
        self.assertFalse(over_limit["checks"]["outside"])

    def test_only_mapped_predictions_affect_detection(self):
        rows = [("AB CD", [["person", 0, 2], ["other", 3, 5]])]
        outputs = [([["person", 0, 2], ["url", 3, 5]], [[0, 2], [3, 5]])]
        stats = compare(rows, outputs, outputs)["main"]
        self.assertEqual(stats["full"], 2)
        self.assertEqual(stats["predictions"], 1)
        self.assertEqual(stats["supported"], 1)
        self.assertEqual(stats["f1"], 1)

    def test_missing_documents_and_bad_ranges_fail(self):
        rows = [("AB", [["phone", 0, 2]])]
        with self.assertRaises(ValueError):
            compare(rows, [([], [])], [])
        with self.assertRaises(ValueError):
            compare(rows, [([], [])], [([], [[0, 3]])])


if __name__ == "__main__":
    unittest.main()
