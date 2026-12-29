import json
import unittest

from excess import breakdown


class ExcessTest(unittest.TestCase):
    def test_replacements_are_counted_once_and_classified_on_their_own_side(self):
        rows = [("é012345678", [["other", 2, 3]])]
        before = [([["street_address", 0, 4]], [[0, 5], [1, 4]])]
        after = [([["phone", 5, 8], ["phone", 6, 8], ["location", 7, 9]], [[4, 10]])]
        self.assertEqual(breakdown(rows, before, after), {
            "documents_changed": 1,
            "removed": {"street_address": 3},
            "added": {"phone": 2, "multiple_labels": 1, "location": 1, "no_prediction": 1},
        })

    def test_offsetting_changes_in_separate_documents_do_not_cancel(self):
        rows = [("private", []), ("private", [])]
        empty = ([], [])
        covered = ([["private", 0, 7]], [[0, 7]])
        change = breakdown(rows, [empty, covered], [covered, empty])
        self.assertEqual(change["documents_changed"], 2)
        self.assertEqual(change["removed"], {"other": 7})
        self.assertEqual(change["added"], {"other": 7})
        self.assertNotIn("private", json.dumps(change))

    def test_invalid_ranges_and_different_document_counts_are_rejected(self):
        rows = [("A", [])]
        for after in [[], [([], [[0, 2]])], [([["phone", 0, 2]], [])]]:
            with self.assertRaises(ValueError):
                breakdown(rows, [([], [])], after)


if __name__ == "__main__":
    unittest.main()
