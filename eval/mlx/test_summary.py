import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

import summary


class SummaryTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)
        metrics = {
            "rps": 1,
            "latency_us": {"p50": 1, "p95": 1, "p99": 1},
            "collections_per_request": 1,
            **{key: {"peak": 1} for key in ("rss", "mlx", "beam")},
        }
        self.row = {
            "profile": "balanced", "backend": "emlx", "models": {}, "selections": {},
            "schedulers": 4, "elixir": "1.20", "otp": "29",
            "versions": dict.fromkeys(("nx", "bumblebee", "axon", "emlx"), "1"),
            "analysis": dict(metrics, requests=2648), "redaction": dict(metrics, requests=192),
            "accuracy": {"sample": {"tp": 2, "fp": 0, "fn": 0, "f1": 1}},
            "spans_sha256": "spans", "redaction_sha256": "output", "scores_sha256": "scores",
        }
        self.write_run(1)

    def write_run(self, workers, scores=(0.5, 1.0), **changes):
        path = self.folder / f"emlx-balanced-{workers}.json"
        path.write_text(json.dumps(dict(self.row, workers=workers, **changes)))
        path.with_suffix(".json.scores").write_text(json.dumps(scores))

    def summarize(self):
        with redirect_stdout(io.StringIO()):
            summary.main(self.folder, ("balanced",))
        return json.loads((self.folder / "summary.json").read_text())["balanced"]["score_drift"]

    def test_confidence_changes_are_measured_for_matching_spans(self):
        self.write_run(4, scores=(0.75, 1.0), scores_sha256="changed")
        self.assertEqual(self.summarize(), {
            "predictions": 2, "changed": 1, "max_abs": 0.25, "mean_abs": 0.125,
            "ordered_scores_match": False,
        })

    def test_equal_predictions_have_no_drift(self):
        self.write_run(4)
        result = self.summarize()
        self.assertTrue(result["ordered_scores_match"])
        self.assertEqual(result["changed"], 0)

    def test_mismatched_predictions_or_environments_still_fail(self):
        for field in ("models", "selections", "spans_sha256", "accuracy", "redaction_sha256", "versions"):
            with self.subTest(field=field):
                self.write_run(4, **{field: "different"})
                with self.assertRaisesRegex(ValueError, field):
                    self.summarize()

    def test_incomplete_or_invalid_scores_fail(self):
        for scores in ([0.5], [0.5, float("nan")]):
            with self.subTest(scores=scores):
                self.write_run(4, scores=scores)
                with self.assertRaises(ValueError):
                    self.summarize()


if __name__ == "__main__":
    unittest.main()
