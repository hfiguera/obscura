"""Check frozen evidence. The current package gate also runs Efficient on synthetic fields."""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from datetime import date
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent
AUDIT = HERE.parent / "generalization"
RECORD = HERE / "v0.3.0.json"
PREVIOUS = HERE / "v0.3.0-candidate.json"
PREVIOUS_PAIRED = HERE / "v0.4.0.json"
PREVIOUS_MINOR = HERE / "v0.5.0.json"
PREVIOUS_PATCH = HERE / "v0.5.1.json"
PREVIOUS_POSTAL = HERE / "v0.5.2.json"
PREVIOUS_CUSTOM = HERE / "v0.5.3.json"
CURRENT = HERE / "v0.5.4.json"
REPLAYS = HERE.parent / "detection_error_analysis"
# Releases 0.5.1–0.5.4 pinned these two shared benchmarks before the EMLX migration.
FROZEN_05X_BENCHMARKS = {
    "../../person_names/run.exs": "person_names.exs.txt",
    "../../redaction_coverage/performance.exs": "redaction_performance.exs.txt",
}
PROFILES = {"fast", "efficient", "balanced", "accurate"}
REQUIRED = {"test_suite", "stable_api", "deterministic_fixtures", "operator_isolation"}
EVIDENCE = {"manifest.json", "PROTOCOL.md", "README.md", "results.json", "controls.json"}
SAMPLE_CHECKS = {
    "gretel": {"precision", "recall", "outside", "no_losses"},
    "urchade": {"precision", "recall", "outside", "no_losses"},
    "pairs": {"no_losses"},
    "negative": {"documents", "replaced"},
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def evidence(record, folder):
    pins = record["evidence"]
    require(set(pins) == EVIDENCE, "Incomplete evidence pins")
    files = {}
    for name in EVIDENCE:
        data = (folder / name).read_bytes()
        require(hashlib.sha256(data).hexdigest() == pins[name], f"Evidence changed: {name}")
        if name.endswith(".json"):
            files[name] = json.loads(data)
    return files["manifest.json"], files["results.json"], files["controls.json"]


def failed(checks, expected):
    require(set(checks) == expected and all(type(ok) is bool for ok in checks.values()),
            "Missing, unknown or non-boolean check")
    return {name for name, ok in checks.items() if not ok}


def signals(sample, controls):
    """Use individual checks so editing a summary cannot hide a regression."""
    profiles = sample["profiles"]
    require(set(profiles) == set(controls["performance"]) ==
            set(controls["development"]["checks"]) == PROFILES, "Incomplete profile matrix")
    losses, development, latency = set(), set(), set()
    for profile, rows in profiles.items():
        require(set(rows) == set(SAMPLE_CHECKS), "Incomplete sample matrix")
        for section, expected in SAMPLE_CHECKS.items():
            row = rows[section]
            failures = failed(row["checks"], expected)
            if "no_losses" in expected:
                exposed = row["newly_exposed"]
                require(type(exposed) is int and exposed >= 0 and
                        row["checks"]["no_losses"] is (exposed == 0), "Exposure flag mismatch")
            for key in failures:
                losses.add(f"{profile}/{section}/{key}")
        checks = controls["development"]["checks"][profile]
        for key in failed(checks, {"coverage", "precision"}):
            development.add(f"{profile}/{key}")
        perf = controls["performance"][profile]
        require(perf["review"] is (perf["p95_change"] > 0.10), "Latency flag mismatch")
        if perf["review"]:
            latency.add(profile)

    privacy = failed(controls["privacy"]["checks"], PROFILES | {"supplied", "independent"})
    blockers = {f"privacy/{name}" for name in privacy}
    require(sorted(losses) == sorted(sample["failed_checks"]) and
            sorted(development | blockers) == sorted(controls["failed_checks"]) and
            sorted(latency) == sorted(controls["latency_review"]), "Inconsistent audit summaries")
    return blockers, losses | development | {f"{p}/latency" for p in latency}


def nonempty(item, keys):
    require(all(isinstance(item.get(k), str) and item[k].strip() for k in keys),
            "Missing review details")


def assess(record, manifest, sample, controls):
    require(type(record["policy"]) is int and record["policy"] == 1, "Unknown release policy")
    nonempty(record, ("release", "candidate", "baseline"))
    require(manifest["revisions"] == sample["revisions"] == controls["revisions"] ==
            {"main": record["candidate"], "tag": record["baseline"]}, "Revision mismatch")
    for key in ("sample", "sections"):
        require(manifest[key] == sample[key], "Sample mismatch")

    blockers, checks = signals(sample, controls)
    frozen = "hold" if checks or blockers else "pass"
    return classify(record, frozen, blockers, checks, REQUIRED)


def classify(record, frozen, blockers, checks, required_names):
    required = record["required_checks"]
    require(set(required) == required_names and set(required.values()) <= {"pass", "fail"},
            "Missing or unknown required check")
    blockers.update(k for k, value in required.items() if value == "fail")
    historical = record["policy"] == 1
    decisions = {"block": sorted(blockers)}
    if historical:
        # Reproduce the original review without applying its approval process to releases.
        decisions.update(review=[], track=[], accepted=[])
    else:
        decisions["advisory"] = []
    require(isinstance(record["findings"], list), "Expected a list of findings")
    seen, assigned = set(), set()
    for finding in record["findings"]:
        nonempty(finding, ("id", "impact", "rationale", "owner", "next"))
        name, kind = finding["id"], finding["classification"]
        require(re.fullmatch("[a-z][a-z0-9-]+", name) and name not in seen, "Invalid or duplicate ID")
        seen.add(name)
        require(kind in decisions and kind != "accepted", "Unknown classification")
        keys = finding["checks"]
        require(isinstance(keys, list) and (keys or kind == "block"), "Missing finding checks")
        for key in keys:
            require(key in checks and key not in assigned, "Unknown or duplicate finding check")
            require(kind != "track" or key.endswith("/outside"), "This check needs review")
            assigned.add(key)
        if "acceptance" in finding:
            require(kind == "review", "Only review items can be accepted")
            approval = finding["acceptance"]
            nonempty(approval, ("maintainer", "decision_url", "date", "residual_risk", "revisit"))
            date.fromisoformat(approval["date"])
            require(re.fullmatch(r"https://[^/\s]+/\S+", approval["decision_url"]),
                    "Missing decision link")
            require(approval["candidate"] == record["candidate"] and
                    approval["release"] == record["release"] and
                    sorted(approval["checks"]) == sorted(keys), "Stale risk acceptance")
            kind = "accepted"
        decisions[kind].append(name)
    require(assigned == checks, "Unclassified regression")
    status = "eligible"
    if decisions["block"]:
        status = "blocked"
    elif historical and decisions["review"]:
        status = "review_required"
    return {"release": record["release"], "candidate": record["candidate"],
            "frozen_audit": frozen,
            "status": status, "findings": decisions}


def verify_file(path, digest):
    require(hashlib.sha256(path.read_bytes()).hexdigest() == digest,
            f"Evidence changed: {path.name}")


def followup(record, folder, package=None):
    """Resolve only the replayed disclosures. Keep the original audit intact."""
    verify_file(RECORD, record["prior_sha256"])
    prior = review(RECORD, folder)
    require(record["release"] == prior["release"] and
            record["prior_candidate"] == prior["candidate"] and
            re.fullmatch(r"[0-9a-f]{40}", record["candidate"]) and
            record["candidate"] != prior["candidate"], "Invalid follow-up scope")
    require(re.fullmatch(r"[0-9a-f]{64}", record["package_sha256"]), "Invalid package pin")
    if package is not None:
        verify_file(package, record["package_sha256"])

    fixes = {"ipv4-period": ["ipv4.md"],
             "hybrid-context": ["hybrid-disclosures.md", "clinical-admissions.md"]}
    require(set(prior["findings"]["review"]) == set(record["resolved"]) == set(fixes),
            "Incomplete or unknown remediation")
    for name, files in fixes.items():
        pins = record["resolved"][name]
        require(set(pins) == set(files), "Missing replay evidence")
        for filename in files:
            verify_file(REPLAYS / filename, pins[filename])

    # These are comparisons against the immediate parent of each fix,
    # not additional checks on the original blind sample.
    checks = {"balanced/latency", "balanced/gretel/precision", "accurate/gretel/precision"}
    report = classify(record, prior["frozen_audit"], set(prior["findings"]["block"]),
                      checks, REQUIRED | {"clean_consumer"})
    report["findings"]["advisory"].extend(prior["findings"]["track"])
    report["resolved"] = sorted(fixes)
    report["prior_candidate"] = prior["candidate"]
    report["package_verified"] = package is not None
    return report


def latency_alert(timing):
    before, after = (timing[side]["p95"] for side in ("before", "after"))
    require(len(before) == len(after) == 2 and min(before + after) > 0 and
            timing["corpus"] == "de77de67dcf7ad50923f3ef68f1b6f7c0ea0305197b1125c444701abf1081b9b",
            "Invalid timing evidence")
    baseline, candidate = median(before), median(after)
    change = 100 * (candidate / baseline - 1)
    require(round(change, 2) == timing["p95_change_percent"], "Latency mismatch")
    # Compare the measured medians directly. The displayed percentage is rounded.
    return 10 * candidate > 11 * baseline


SPLITS = {
    "generated_large_template_heldout": (648, 1984),
    "synth_dataset_v2_all": (1500, 2863),
    "nemotron_pii_test_subset_all": (500, 4086),
    "gretel": (5000, 13039),
}


POSTAL_EVIDENCE = {
    "consumer.sh", "hybrid.exs", "readers.exs", "workers.py", "worker-results.json",
    "../rc051/migration.exs", "../rc051/time.sh", "../rc051/score.py", "../rc051/results.json",
    "../rc040/score.py", "../../person_names/compare.py", "../../person_names/run.exs",
    "../../redaction_coverage/performance.exs", "../../postal_location/benchmark.py",
    "../../postal_location/workers/run.exs", "../../postal_location/detach/ingest.exs",
    "../../postal_location/detach/results.json", "../../postal_location/gates/controls.exs",
    "../../shared_scanning/bench.py", "../../shared_scanning/run.exs",
}


def check_workers(workers, postal):
    """Require complete paired worker replays against the reviewed postal build."""
    require(workers["input_sha256"] == postal["input_sha256"] and
            workers["entities"] == postal["entities"] and len(workers["entities"]) == 14 and
            workers["rounds"] == {"verify": 1, "verify_many": 1, "redact": 6, "many": 4} and
            set(workers["profiles"]) == set(postal["profiles"]) == {"fast", "efficient"},
            "Different worker comparison")
    for profile, rows in workers["profiles"].items():
        require(set(rows) == set(SPLITS) | {"all"}, "Missing worker dataset")
        for ds, row in rows.items():
            expected = postal["profiles"][profile][ds]
            size = SPLITS[ds][0] if ds in SPLITS else 7648
            batches = sum((n + 31) // 32 for n, _ in SPLITS.values()) if ds == "all" else (size + 31) // 32
            require(row["documents"] == size, "Missing worker documents")
            for side, build in (("before", "release"), ("after", "new")):
                for digest in ("output_sha256", "many_sha256"):
                    require(row[side][digest] == expected[digest][build], "Worker outputs changed")
                for action, calls in (("redact", size), ("many", batches)):
                    for mode in ("cold", "warm"):
                        t = row[side][action][mode]
                        require(t["calls"] == calls and len(t["means"]) == workers["rounds"][action]
                                and min(t["means"]) > 0 and 0 < t["p50"] <= t["p95"]
                                and abs(t["mean"] - median(t["means"])) < 0.0011
                                and abs(t["us_per_doc"] - t["mean"] * calls / size) < 0.0011,
                                "Invalid worker timings")


def check_postal_controls(checks, blockers, signals):
    before, after = (checks["readers"][side] for side in ("before", "after"))
    if (before != after or after["cases"] != 688 or after["outside_match"] or
            after["trace_sha256"] != "f81d97ba9984c133054b2d572d9df1ced82ade38c2b9a58ab4823bb6c9b86113"):
        blockers.add("operator_isolation")
    if after["unexpected_values"] or after["differing"]:
        signals.add("efficient/reader-boundaries")
    for p in ("fast", "efficient"):
        old, new = (checks["postal_controls"][side][p] for side in ("before", "after"))
        if (old["negative"] != new["negative"] or new["negative"]["exact_location"] or
                new["positive"] != {"cases": 12, "exact_location": 12, "any_replacement": 12}):
            blockers.add(f"{p}/controls")


def check_patch(results, blockers, signals, postal=None):
    """Check each split independently so gains cannot offset a disclosure."""
    inputs = sorted(results["inputs"])
    require(results["default_matches_fast"] == {"before": inputs, "after": inputs},
            "Incomplete default parity checks")
    reference = results["profiles"]["fast"]["timing"]["datasets"]
    for name, row in results["profiles"].items():
        require(set(row["datasets"]) == set(SPLITS), "Incomplete split comparison")
        for key, (documents, labels) in {**SPLITS, "all": (7648, 21972)}.items():
            sample = row["all"] if key == "all" else row["datasets"][key]
            old, new = sample["before"], sample["after"]
            require(sample["documents"] == documents and
                    old["annotations"] == new["annotations"] == labels and
                    old["supported_annotations"] == new["supported_annotations"],
                    "Incomplete split")
            if key == "all":
                require(old["supported_annotations"] == 20417, "Different supported labels")
            if sample["lost_bytes"] or sample["lost_exact"]:
                blockers.add(f"{name}/loss")
            if postal is not None:
                if name in postal["profiles"]:
                    expected = postal["profiles"][name][key]
                    edits = sample["edits"]
                    added = sum(edits["added"].values())
                    require(set(edits["added"]) | set(edits["removed"]) <= {"location", "street_address"}
                            and added == sum(edits["added_by_overlap"].values())
                            and new["predictions"] - old["predictions"] == added - sum(edits["removed"].values()),
                            "Unexpected postal edits")
                    for counts, build in ((old, "release"), (new, "new")):
                        require("location" in counts and all(counts[k] == expected[build][k] for k in counts),
                                "Unreviewed postal predictions or coverage")
                    require(all(sample[k] == v for k, v in expected["changes_from"]["release"].items()),
                            "Unreviewed postal deltas")
                elif changed(sample):
                    blockers.add(f"{name}/output")
            elif key in SPLITS and key != "gretel" and changed(sample):
                blockers.add(f"{name}/output")
            for counts in (old, new):
                for metric, total in (("f1", "annotations"), ("supported_f1", "supported_annotations")):
                    require(counts[metric] == 2 * counts["exact"] / (counts[total] + counts["predictions"]),
                            "Inconsistent F1")
            if new["f1"] < old["f1"] or new["supported_f1"] < old["supported_f1"]:
                signals.add(f"{name}/f1")
            if sample["added_outside"]:
                signals.add(f"{name}/outside")
        for side in ("before", "after"):
            for field in ("predictions", "exact", "full", "annotated_bytes", "covered_bytes",
                          "outside_bytes", "supported_annotations"):
                require(row["all"][side][field] == sum(r[side][field] for r in row["datasets"].values()),
                        "Inconsistent split totals")
        for run in ("timing", "repeat", "sensitivity", "confirm"):
            if run not in row:
                continue
            splits = row[run]["datasets"]
            require(set(splits) == set(SPLITS), "Missing split timings")
            for dataset, timing in splits.items():
                require(timing["documents"] == 64 and timing["corpus"] == reference[dataset]["corpus"],
                        "Timing split changed")
                for q in ("p50", "p95"):
                    a, b = (timing[side][q] for side in ("before", "after"))
                    require(len(a) == len(b) == 2 and min(a + b) > 0 and
                            round(100 * (median(b) / median(a) - 1), 2) == timing[q + "_change_percent"],
                            "Invalid split latency")


def check_05x(results, checks, blockers, signals, patch, postal=None, custom=False, patterns=False):
    """Compare each release against its own baseline and reviewed changes."""
    previous = "rc051" if postal is not None else ("rc050" if patch else "rc040")
    custom = custom or patterns
    if custom:
        previous = "rc053" if patterns else "rc052"
    prior = json.loads((HERE / previous / "results.json").read_bytes())
    inputs = prior["inputs"].copy()
    if patch:
        inputs["gretel"] = "CD2B2F4160312FE4951BC2FF489949C17695DDCDD3226C801829690E094EA0CD"
    require(results["inputs"] == inputs, "Comparison inputs changed")
    if patch:
        check_patch(results, blockers, signals, postal)
    for name, row in results["profiles"].items():
        reference = prior["profiles"][name]
        require(row["before"] == reference["after"], "Baseline output mismatch")
        if custom:
            for dataset, sample in row["datasets"].items():
                baseline = reference["datasets"][dataset]["after"]
                require(sample["before"] == {k: v for k, v in baseline.items() if k != "location"},
                        "Baseline split mismatch")
                if changed(sample):
                    blockers.add(f"{name}/output")
            if changed(row["all"]):
                blockers.add(f"{name}/output")
        flagged = f"{name}/latency" in signals
        require(("repeat" in row) == flagged, "Missing or unexpected latency repeat")
        timings = [row["timing"]]
        if flagged:
            latency_alert(row["repeat"])
            timings.append(row["repeat"])
        if patch and postal is None and not custom and name == "accurate":
            followup = latency_alert(row["sensitivity"])
            timings.append(row["sensitivity"])
            require(("confirm" in row) == followup, "Missing or unexpected Accurate follow-up")
            if followup:
                signals.add("accurate/latency-variation")
                latency_alert(row["confirm"])
                timings.append(row["confirm"])
        for timing in timings:
            require(all(timing[key] == reference["timing"][key] for key in
                        ("backend", "elixir", "otp", "schedulers")), "Timing environment changed")
        if postal is not None:
            if name in postal["profiles"]:
                if changed(row):
                    signals.add(f"{name}/postal")
            elif changed(row):
                blockers.add(f"{name}/output")
            if row["controls"]["new_negative_hits"]:
                blockers.add(f"{name}/negative")
        if (postal is None and changed(row)) or changed(row["controls"]):
            blockers.add(f"{name}/output")
    if postal is not None:
        default = results["omitted_profile"]
        fast = results["profiles"]["fast"]
        require(all(v == fast[k] for k, v in default.items()), "Inconsistent default replay")
    elif changed(results["omitted_profile"]):
        blockers.add("default/output")
    if checks["holdout_seed"] != 80391 or checks["holdout_corpus"] != (
            "AA04AC8A7290BA9F7C59CF67BDB990E675FF166D210929799D7F60EC6FC40890"):
        blockers.add("privacy_controls")
    strict = ["unknown_option", "duplicate_option"]
    migration = {"0.5.0": strict, "valid_policy": "dropped", "matching_outputs": 8}
    if custom:
        migration = {"0.5.2": strict, "0.5.3": strict, "valid_policy": "dropped", "matching_outputs": 8}
        if patterns:
            del migration["0.5.2"]
            migration["0.5.4"] = strict
            encodings = {"cl100k_base", "gpt2", "o200k_base", "o200k_harmony",
                         "p50k_base", "p50k_edit", "r50k_base"}
            tokens = checks["tokenizer"]
            if (set(tokens) != encodings or any(
                    row["cases"] != 176 or row["before"] != row["after"] or
                    not re.fullmatch(r"[0-9A-F]{64}", row["after"]) for row in tokens.values())):
                blockers.add("tokenizer")
            if checks["label_and_capture"] != {profile: "pass" for profile in PROFILES}:
                blockers.add("label_and_capture")
        if checks["custom_recognizers"] != {profile: "pass" for profile in PROFILES}:
            blockers.add("custom_recognizers")
        check_postal_controls(checks, blockers, signals)
        if checks["postal_controls"]["before"] != checks["postal_controls"]["after"]:
            blockers.add("postal_controls")
    elif postal is not None:
        del migration["0.5.0"]
        migration.update({"0.5.1": strict, "0.5.2": strict})
    elif patch:
        migration["0.5.1"] = strict
    else:
        migration["0.4.0"] = ["accepted", "accepted"]
    if checks["migration"] != migration:
        blockers.add("migration_guidance")
    if patch and any(c["hybrid_profiles"] != ["fast", "efficient"] for c in checks["consumers"].values()):
        blockers.add("clean_consumer")
    consumer_tests = 3 if patterns else 2
    if checks["unpacked_minimum"] is not True or any(
            c["tests"] != consumer_tests or c["doctests"] != 7 for c in checks["consumers"].values()):
        blockers.add("clean_consumer")
    passed = 1351 if postal is not None else (1333 if patch else 1301)
    expected_ci = {"elixir": "1.20.5", "otp": "29.2.1", "passed": passed,
                   "excluded": 25 if patch else 23, "spacy_passed": 6}
    if patterns:
        expected_ci = {"elixir": "1.20.5", "otp": "29.2.1", "passed": 1462,
                       "excluded": 27, "integration_passed": 11}
    elif custom:
        expected_ci.update(passed=1368, excluded=27, spacy_and_custom_passed=25)
        del expected_ci["spacy_passed"]
    if (checks["ci_base"] != expected_ci or
            checks["compatibility"] != ["1.17.3/27.3.4.15", "1.18.4/27.3.4.15", "1.19.5/28.5"] or
            checks["optional_checks"] != ["1.17.3", "1.18.4", "1.19.5", "1.20.5"]):
        blockers.add("test_suite")


def changed(row):
    return row["before"] != row["after"] or any(row[k] for k in (
        "changed_documents", "lost_exact", "lost_bytes", "gained_bytes", "added_outside", "removed_outside"))


def paired_release(record, package):
    """Verify paired comparisons without changing the previous release rules."""
    patterns = record["policy"] == 8
    custom = record["policy"] in (7, 8)
    patch = record["policy"] in (5, 6, 7, 8)
    if custom:
        version, baseline = "v0.5.3", "2d0d661838c13af1de92a83a83e0f3367ef1df95"
        folder = HERE / "rc053"
        scripts = {"consumer.sh", "hybrid.exs", "recognizers.exs",
                   "../rc052/readers.exs", "../rc052/results.json", "../rc051/migration.exs",
                   "../rc051/time.sh", "../rc051/score.py", "../rc040/score.py",
                   "../../person_names/compare.py", "../../person_names/run.exs",
                   "../../postal_location/gates/controls.exs", "../../redaction_coverage/performance.exs"}
        if patterns:
            version, baseline = "v0.5.4", "f48c7311a1eb9b74c095096c925ce0f349c066cb"
            folder = HERE / "rc054"
            scripts.remove("../rc052/results.json")
            scripts.update({"../rc053/results.json", "../rc053/recognizers.exs", "tokens.exs"})
    elif record["policy"] == 6:
        version, baseline = "v0.5.2", "15c957f100e2fecc301a6ce831875f6531f82e24"
        folder = HERE / "rc052"
        scripts = POSTAL_EVIDENCE
    elif patch:
        version, baseline = "v0.5.1", "c1ce1049cce363638db650e7d70640cef5aa7b77"
        folder = HERE / "rc051"
        scripts = {"consumer.sh", "hybrid.exs", "migration.exs", "time.sh", "../rc040/score.py",
                   "../rc050/results.json", "../../person_names/compare.py",
                   "../../person_names/run.exs", "../../redaction_coverage/performance.exs"}
    elif record["policy"] == 4:
        version, baseline = "v0.5.0", "df783413c7bc8d4896ee73da5aacca0b39a7bcab"
        folder = HERE / "rc050"
        scripts = {"consumer.sh", "migration.exs", "../rc040/default.exs", "../rc040/score.py",
                   "../rc040/results.json", "../../person_names/compare.py"}
    else:
        version, baseline = "v0.4.0", "8e7c8631410cd1401cf1af2da69f37b35a1b204f"
        folder = HERE / "rc040"
        scripts = {"default.exs"}
    pins = record["evidence"]
    require(set(pins) == scripts | {"PROTOCOL.md", "score.py", "results.json", "verification.json"},
            "Incomplete release evidence")
    for name, digest in pins.items():
        path = folder / name
        if patch and name in FROZEN_05X_BENCHMARKS:
            path = HERE / "rc051" / "frozen" / FROZEN_05X_BENCHMARKS[name]
        verify_file(path, digest)
    results = json.loads((folder / "results.json").read_bytes())
    checks = json.loads((folder / "verification.json").read_bytes())
    source = checks["comparison_source"] if record["policy"] >= 4 else checks["candidate"]
    require(record["release"] == version and
            results["baseline"] == record["baseline"] == baseline and
            record["candidate"] == checks["candidate"] and
            results["candidate"] == source and re.fullmatch(r"[0-9a-f]{40}", source) and
            re.fullmatch(r"[0-9a-f]{40}", record["candidate"]), "Revision mismatch")
    digest = record["package_sha256"]
    require(digest == checks["package_sha256"] and re.fullmatch(r"[0-9a-f]{64}", digest),
            "Invalid package pin")
    if package is not None:
        verify_file(package, digest)

    require(set(results["profiles"]) == set(checks["privacy"]) == PROFILES,
            "Incomplete profile matrix")
    blockers, signals = set(), set()
    consumers = checks["consumers"]
    require(set(consumers) == {"1.17.3", "1.20.5"} and
            all(c["package_sha256"] == digest for c in consumers.values()), "Consumer archive mismatch")
    for consumer in consumers.values():
        if not all(consumer[key] is True for key in ("prod_compile", "cli", "efficient_offline")):
            blockers.add("clean_consumer")
    default = results["omitted_profile"]
    require(default["documents"] == 2648 and default["after"] == results["profiles"]["fast"]["after"],
            "Default differs from Fast")
    if default["lost_bytes"] or default["lost_exact"]:
        blockers.add("default/loss")
    if checks["supplied"] != 108 or checks["callback_isolation"] != 11008:
        blockers.add("operator_isolation")
    if checks["differential_cases"] != 24576 or checks["differential_regressions"] != 0:
        blockers.add("privacy_controls")
    for profile, row in results["profiles"].items():
        require(row["documents"] == 2648 and row["controls"]["documents"] == 320 and
                row["before"]["annotations"] == row["after"]["annotations"] == 8933,
                "Incomplete comparison")
        if checks["privacy"][profile] != {"operator_passed": 779, "holdout_passed": 352,
                                         "holdout_regressions": 0}:
            blockers.add(f"privacy/{profile}")
        for sample in (row, row["controls"]):
            if sample["lost_bytes"] or sample["lost_exact"]:
                blockers.add(f"{profile}/loss")
        if row["controls"]["new_negative_hits"]:
            signals.add(f"{profile}/negative")
        if row["after"]["f1"] < row["before"]["f1"]:
            signals.add(f"{profile}/f1")
        if latency_alert(row["timing"]):
            signals.add(f"{profile}/latency")

    if record["policy"] >= 4:
        postal = None
        if record["policy"] == 6:
            postal = json.loads((folder / "../../postal_location/detach/results.json").read_bytes())
            workers = json.loads((folder / "worker-results.json").read_bytes())
            check_workers(workers, postal)
            check_postal_controls(checks, blockers, signals)
        check_05x(results, checks, blockers, signals, patch, postal, custom, patterns)
    report = classify(record, "hold" if blockers or signals else "pass", blockers, signals,
                      REQUIRED | {"clean_consumer", "privacy_controls", "migration_guidance"})
    report.update(package_verified=package is not None, baseline=record["baseline"])
    return report


def review(record_path=CURRENT, folder=AUDIT, package=None):
    record = json.loads(record_path.read_bytes())
    if type(record["policy"]) is int and record["policy"] in (3, 4, 5, 6, 7, 8):
        return paired_release(record, package)
    if type(record["policy"]) is int and record["policy"] == 2:
        return followup(record, folder, package)
    require(package is None, "Historical review has no package pin")
    return assess(record, *evidence(record, folder))


def check_current_readers(report, package):
    """Exercise only the archive pinned by the repository, never an external record."""
    current = json.loads(CURRENT.read_bytes())
    if report["release"] != current["release"] or report["status"] != "eligible":
        return
    with tempfile.TemporaryDirectory() as folder:
        archive = Path(folder) / "candidate.tar"
        archive.write_bytes(package.read_bytes())
        verify_file(archive, current["package_sha256"])
        run = subprocess.run(
            ["elixir", str(HERE.resolve() / "reader_gate.exs"), str(archive)],
            cwd=folder, env={**os.environ, "MIX_ENV": "prod"}, stdout=sys.stderr, check=False)
    if run.returncode:
        report["findings"]["block"].append("operator_isolation")
        report["status"] = "blocked"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--record", type=Path, default=CURRENT)
    parser.add_argument("--package", type=Path, help="verify the tested Hex tarball")
    parser.add_argument("--audit", type=Path, default=AUDIT)
    parser.add_argument("--gate", action="store_true", help="require eligibility and the candidate tarball")
    args = parser.parse_args()
    try:
        report = review(args.record, args.audit, args.package)
        if args.gate and report.get("package_verified"):
            check_current_readers(report, args.package)
    except (AttributeError, KeyError, OSError, TypeError, ValueError) as exc:
        print(f"Invalid release evidence or decision ({type(exc).__name__}): {exc}", file=sys.stderr)
        return 2
    print(json.dumps(report, indent=2))
    if args.gate and report.get("package_verified") is False:
        print("Candidate gate requires --package with the tested tarball.", file=sys.stderr)
        return 1
    return int(args.gate and report["status"] != "eligible")


if __name__ == "__main__":
    sys.exit(main())
