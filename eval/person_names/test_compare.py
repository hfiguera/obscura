import unittest

from compare import compare


class ComparisonTest(unittest.TestCase):
    def test_gains_cannot_hide_a_partial_loss_on_a_different_person(self):
        names = [["person", 0, 6], ["person", 7, 15]]
        old = [[names, [names[0]], [[0, 6]], 0]]
        new = [[names, [names[1]], [[0, 4], [7, 15]], 0]]
        result = compare(old, new)
        self.assertEqual(result["lost_bytes"], 2)
        self.assertEqual(result["gained_bytes"], 8)
        self.assertEqual(result["lost_exact"], 1)
        self.assertEqual(result["before"]["exact"], result["after"]["exact"])

    def test_split_annotations_and_overlapping_ranges(self):
        names = [["person", 0, 3], ["person", 4, 10]]
        old = [[names, [], [], 0]]
        new = [[names, [["person", 0, 10]], [[0, 6], [5, 10]], 0]]
        result = compare(old, new)
        self.assertEqual(result["after"]["false_positive"], 1)
        self.assertEqual(result["after"]["fully_covered"], 2)
        self.assertEqual(result["gained_bytes"], 9)
        self.assertEqual(result["added_outside"], 1)

    def test_rejects_unpaired_observations(self):
        row = [[["person", 0, 4]], [], [], 0]
        with self.assertRaises(ValueError):
            compare([row], [])
        with self.assertRaises(ValueError):
            compare([row], [[[], [], [], 0]])
