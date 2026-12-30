import hashlib
import json
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from review import AUDIT, CURRENT, HERE, RECORD, assess, evidence, followup, review


class ReviewTest(unittest.TestCase):
    def setUp(self):
        self.record = json.loads(RECORD.read_bytes())
        self.manifest, self.sample, self.controls = evidence(self.record, AUDIT)
        self.ip, self.context, self.outside = self.record["findings"]

    def assess(self):
        return assess(self.record, self.manifest, self.sample, self.controls)

    def accept(self, item):
        item["acceptance"] = dict(
            maintainer="test-reviewer", decision_url="https://example.org/review",
            date="2026-01-01", residual_risk="Synthetic test only", revisit="Next release",
            candidate=self.record["candidate"], release=self.record["release"],
            checks=item["checks"].copy(),
        )

    def test_original_hold_and_current_decision_are_distinct(self):
        report = review(RECORD)
        self.assertEqual(report["frozen_audit"], "hold")
        self.assertEqual(len(self.sample["failed_checks"]), 8)
        self.assertEqual(report["status"], "review_required")
        self.assertEqual(report["findings"], dict(
            block=[], review=["ipv4-period", "hybrid-context"],
            track=["outside-label-growth"], accepted=[]))

    def test_all_review_items_need_explicit_release_specific_acceptance(self):
        self.accept(self.ip)
        self.assertEqual(self.assess()["status"], "review_required")
        self.accept(self.context)
        report = self.assess()
        self.assertEqual(report["status"], "eligible")
        self.assertEqual(report["frozen_audit"], "hold")
        approval = self.ip["acceptance"]
        for field, value in [("candidate", "another"), ("release", "v9"), ("checks", []),
                             ("maintainer", ""), ("decision_url", "pending"), ("date", "invalid"),
                             ("residual_risk", " "), ("revisit", "")]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                self.ip["acceptance"] = {**approval, field: value}
                self.assess()

    def test_nonwaivable_failures_take_precedence(self):
        self.accept(self.ip)
        self.accept(self.context)
        for key in self.record["required_checks"]:
            self.record["required_checks"][key] = "fail"
            self.assertEqual(self.assess()["status"], "blocked")
            self.record["required_checks"][key] = "pass"
        self.controls["privacy"]["checks"]["efficient"] = False
        self.controls["failed_checks"].append("privacy/efficient")
        self.assertEqual(self.assess()["findings"]["block"], ["privacy/efficient"])

    def test_confirmed_material_disclosure_cannot_be_accepted(self):
        self.context["classification"] = "block"
        self.assertEqual(self.assess()["status"], "blocked")
        self.accept(self.context)
        with self.assertRaises(ValueError):
            self.assess()

    def test_independent_blocker_overrides_accepted_audit_findings(self):
        self.accept(self.ip)
        self.accept(self.context)
        self.record["findings"].append(dict(
            id="independent-disclosure", classification="block", checks=[],
            impact="Unintended disclosure", rationale="Confirmed in separate testing",
            owner="Privacy maintainers", next="Fix and retest",
        ))
        report = self.assess()
        self.assertEqual(report["status"], "blocked")
        self.assertEqual(report["findings"]["block"], ["independent-disclosure"])

    def test_exposure_counts_must_agree_with_pass_flags(self):
        self.sample["profiles"]["fast"]["pairs"]["newly_exposed"] = 1
        with self.assertRaisesRegex(ValueError, "Exposure flag mismatch"):
            self.assess()

    def test_loss_cannot_be_downgraded_to_tracking_or_silently_ignored(self):
        for kind in ("track", "accepted", "ignored"):
            self.ip["classification"] = kind
            with self.assertRaises(ValueError):
                self.assess()
        self.record["findings"].remove(self.ip)
        with self.assertRaisesRegex(ValueError, "Unclassified"):
            self.assess()

    def test_no_double_counting_unknown_checks_or_unsupported_judgments(self):
        for key in (self.ip["checks"][0], "fast/gretel/precision"):
            self.context["checks"].append(key)
            with self.assertRaises(ValueError):
                self.assess()
            self.context["checks"].pop()
        self.outside["rationale"] = ""
        with self.assertRaises(ValueError):
            self.assess()

    def test_missing_evidence_and_inconsistent_summaries_fail_closed(self):
        self.sample["failed_checks"].clear()
        with self.assertRaises(ValueError):
            self.assess()
        with TemporaryDirectory() as tmp:
            with self.assertRaises(FileNotFoundError):
                review(RECORD, folder=Path(tmp))
        self.record["evidence"]["results.json"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            evidence(self.record, AUDIT)

    def test_wrong_candidate_or_incomplete_profile_rejected(self):
        self.controls["revisions"]["main"] = "different"
        with self.assertRaisesRegex(ValueError, "Revision"):
            self.assess()
        self.controls["revisions"] = self.manifest["revisions"]
        del self.sample["profiles"]["accurate"]
        with self.assertRaisesRegex(ValueError, "profile"):
            self.assess()

    def test_new_latency_flag_requires_review(self):
        row = self.controls["performance"]["fast"]
        row.update(p95_change=0.11, review=True)
        self.controls["latency_review"].append("fast")
        with self.assertRaisesRegex(ValueError, "Unclassified"):
            self.assess()

    def test_candidate_preserves_history_and_requires_its_own_decisions(self):
        record = json.loads(CURRENT.read_bytes())
        for item in record["findings"]:
            item.pop("acceptance", None)
        report = followup(record, AUDIT)
        self.assertEqual(report["prior_candidate"], review(RECORD)["candidate"])
        self.assertEqual(report["frozen_audit"], "hold")
        self.assertEqual(report["resolved"], ["hybrid-context", "ipv4-period"])
        self.assertEqual(report["findings"], dict(
            block=[], review=["partial-address-precision", "balanced-latency"],
            track=["outside-label-growth"], accepted=[]))
        self.assertEqual(report["status"], "review_required")
        self.assertFalse(report["package_verified"])

    def test_followup_rejects_incomplete_or_changed_evidence(self):
        for mutation in (
            lambda r: r.update(prior_candidate="stale"),
            lambda r: r.update(prior_sha256="0" * 64),
            lambda r: r["resolved"].pop("ipv4-period"),
            lambda r: r["resolved"]["hybrid-context"].pop("clinical-admissions.md"),
            lambda r: r["resolved"]["ipv4-period"].update({"ipv4.md": "0" * 64}),
            lambda r: r["findings"].pop(),
            lambda r: r["required_checks"].pop("clean_consumer"),
        ):
            record = json.loads(CURRENT.read_bytes())
            mutation(record)
            with self.assertRaises(ValueError):
                followup(record, AUDIT)
        with self.assertRaisesRegex(ValueError, "Evidence changed"):
            review(package=RECORD)

    def test_candidate_acceptance_is_bound_to_the_artifact_and_cannot_clear_failure(self):
        self.record = json.loads(CURRENT.read_bytes())
        for item in self.record["findings"]:
            self.accept(item)
            item["acceptance"]["package_sha256"] = self.record["package_sha256"]
        self.assertEqual(followup(self.record, AUDIT)["status"], "eligible")
        self.record["required_checks"]["clean_consumer"] = "fail"
        self.assertEqual(followup(self.record, AUDIT)["status"], "blocked")
        self.record["package_sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "Stale package"):
            followup(self.record, AUDIT)

    def test_gate_requires_matching_package_and_explicit_decisions(self):
        def run(*args):
            return subprocess.run([sys.executable, "-B", HERE / "review.py", *args],
                                  capture_output=True, check=False)

        self.assertEqual(run().returncode, 0)
        self.assertEqual(run("--record", HERE / "absent.json").returncode, 2)

        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "decision.json"
            package = Path(tmp) / "example.tar"
            package.write_bytes(b"test artifact")
            self.record = json.loads(CURRENT.read_bytes())
            self.record["package_sha256"] = hashlib.sha256(package.read_bytes()).hexdigest()
            for item in self.record["findings"]:
                item.pop("acceptance", None)
            path.write_text(json.dumps(self.record))
            args = ["--gate", "--record", path]
            self.assertEqual(run(*args, "--package", package).returncode, 1)
            for item in self.record["findings"]:
                self.accept(item)
                item["acceptance"]["package_sha256"] = self.record["package_sha256"]
            path.write_text(json.dumps(self.record))
            self.assertEqual(run(*args).returncode, 1)
            self.assertEqual(run(*args, "--package", package).returncode, 0)
            package.write_bytes(b"different artifact")
            self.assertEqual(run(*args, "--package", package).returncode, 2)


if __name__ == "__main__":
    unittest.main()
