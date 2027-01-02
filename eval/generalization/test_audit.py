import copy
import json
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import audit
from audit import MANIFEST, PROFILES, failures, negative, paired, validate_run
from freeze import choose, convert, normalized
from probes import marked, negatives, pairs


class SampleTest(unittest.TestCase):
    def test_excludes_prior_normalizations_and_deduplicates_before_sampling(self):
        rows = ["Ａ", "a", "B", "b", "c", "d"]
        seen = {normalized("A ")}
        selected = choose(rows, 2, seen, str, lambda text: [text, None if text == "d" else []])
        self.assertEqual({normalized(t) for t, _ in selected}, {"b", "c"})
        with self.assertRaises(ValueError):
            choose(rows, 1, seen, str, lambda t: [t, None if t == "d" else []])

    def test_inclusive_token_spans_map_to_utf8_and_retain_unknowns(self):
        text, spans = convert({"tokenized_text": ["📧", "João", "Li", "七"],
                               "ner": [[1, 2, "Person"], [3, 3, "unknown"]]})
        self.assertEqual(spans, [["person", 5, 13], ["other", 14, 17]])
        self.assertEqual(text.encode()[5:13].decode(), "João Li")
        with self.assertRaises(ValueError):
            convert({"tokenized_text": ["a"], "ner": [[0, 1, "person"]]})

    def test_probes_are_paired_and_offsets_are_valid(self):
        rows = list(pairs())
        self.assertEqual(len(rows), 128)
        self.assertEqual(len(set(g for g, _, _ in rows)), 8)
        self.assertEqual(len(list(negatives())), 64)
        for kind, a, b in rows:
            self.assertNotEqual(a[0], b[0])
            values = [t.encode()[i:j].decode() for t, [(_, i, j)] in (a, b)]
            if kind not in ("phone", "weekday"):
                self.assertEqual(*values)
            self.assertTrue(all(values))

    def test_mismatched_input_or_incomplete_run_is_rejected(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "sample.json"
            path.write_text("[]")
            with self.assertRaises(ValueError):
                audit.load_sample(path)

        data = dict(sample=MANIFEST["sample"], revision=MANIFEST["revisions"]["main"],
                    profiles={p: [None] * 2880 for p in PROFILES})
        self.assertEqual(set(validate_run(data, "main")), set(PROFILES))
        for key, value in [("revision", MANIFEST["revisions"]["tag"]),
                           ("sample", "bad"), ("profiles", {})]:
            with self.assertRaises(ValueError):
                validate_run({**data, key: value}, "main")
        data["profiles"]["balanced"].pop()
        with self.assertRaises(ValueError):
            validate_run(data, "main")


class MeasurementTest(unittest.TestCase):
    def test_pair_counts_distinguish_exact_detection_and_partial_coverage(self):
        a = marked("📋 {}", "person", "Mia")
        b = marked("X {}", "person", "Mia")
        tag = [(a[1], [[5, 8]]), ([], [])]
        main = [([], [[5, 7]]), ([], [[0, 5], [1, 4]])]
        report = paired([a, b], tag, main, ["pair"])
        result = report["groups"]["pair"]
        self.assertEqual(result["tag"]["exact_left_only"], 1)
        self.assertEqual(result["main"]["full_right_only"], 1)
        self.assertEqual(result["main"]["exact_neither"], 1)
        self.assertEqual(result["main"]["right_outside"], 2)
        self.assertEqual(report["newly_exposed"], 1)
        self.assertFalse(report["checks"]["no_losses"])
        self.assertNotIn("Mia", json.dumps(report))
        with self.assertRaises(ValueError):
            paired([a, b], tag, main[:-1], ["pair"])

    def test_negatives_gate_document_and_byte_counts_independently(self):
        rows = [("abcd", []), ("efgh", [])]
        one = [([], [[0, 3], [2, 4]]), ([], [])]
        two = [([], [[0, 1]]), ([], [[0, 1]])]
        self.assertEqual(negative(rows, one, two)["checks"], dict(documents=False, replaced=True))
        self.assertEqual(negative(rows, two, one)["checks"], dict(documents=True, replaced=False))
        with self.assertRaises(ValueError):
            negative(rows, one, [([], []), ([], [[3, 5]])])

    def test_failure_on_one_source_and_profile_is_not_pooled_away(self):
        passed = {"checks": {"no_losses": True}}
        profiles = {p: {s: copy.deepcopy(passed) for s in ("gretel", "urchade")} for p in PROFILES}
        profiles["efficient"]["urchade"]["checks"]["no_losses"] = False
        self.assertEqual(failures(profiles), ["efficient/urchade/no_losses"])


class ControlTest(unittest.TestCase):
    def test_development_benchmarks_reject_model_drift_and_fallback(self):
        import controls
        reference = json.loads((audit.HERE.parent / "release_candidate/benchmarks.json").read_bytes())
        backend = reference["performance"]["balanced"]["backend"]["primary"]["backend"]
        gpu = dict(actual_backend=backend, actual_device="gpu", fallback_occurred=False)
        model = {"primary": dict(backend=gpu, model_revision="one")}
        profiles = {p: dict(runtime=model if p in ("balanced", "accurate") else {}) for p in PROFILES}
        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            for name, protocol in [("detection_error_analysis", "detection_error_analysis_v1"),
                                   ("redaction_coverage", "default_redaction_coverage_v1")]:
                for version in ("tag", "main"):
                    path = folder / f"{name}-{version}.json"
                    path.write_text(json.dumps(dict(protocol=protocol, profiles=profiles)))
            controls.check_runtimes(folder)
            model["primary"]["model_revision"] = "two"
            path.write_text(json.dumps(dict(protocol=protocol, profiles=profiles)))
            with self.assertRaises(ValueError):
                controls.check_runtimes(folder)
            for file in folder.glob("*.json"):
                file.write_text(file.read_text().replace('false', 'true').replace('"two"', '"one"'))
            with self.assertRaises(ValueError):
                controls.check_runtimes(folder)
