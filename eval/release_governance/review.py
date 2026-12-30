"""Check a release review against frozen aggregate evidence. No model or raw inputs."""
import argparse
import hashlib
import json
import re
import sys
from datetime import date
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent
AUDIT = HERE.parent / "generalization"
RECORD = HERE / "v0.3.0.json"
PREVIOUS = HERE / "v0.3.0-candidate.json"
CURRENT = HERE / "v0.4.0.json"
REPLAYS = HERE.parent / "detection_error_analysis"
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


def paired_release(record, package):
    """Check the paired 0.4.0 comparison independently of the historical audit."""
    pins = record["evidence"]
    require(set(pins) == {"PROTOCOL.md", "score.py", "default.exs", "results.json", "verification.json"},
            "Incomplete release evidence")
    folder = HERE / "rc040"
    for name, digest in pins.items():
        verify_file(folder / name, digest)
    results = json.loads((folder / "results.json").read_bytes())
    checks = json.loads((folder / "verification.json").read_bytes())
    require(record["release"] == "v0.4.0" and
            results["baseline"] == record["baseline"] == "8e7c8631410cd1401cf1af2da69f37b35a1b204f" and
            record["candidate"] == results["candidate"] == checks["candidate"] and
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
        timing = row["timing"]
        before, after = (timing[side]["p95"] for side in ("before", "after"))
        require(len(before) == len(after) == 2 and min(before + after) > 0 and
                timing["corpus"] == "de77de67dcf7ad50923f3ef68f1b6f7c0ea0305197b1125c444701abf1081b9b",
                "Invalid timing evidence")
        change = 100 * (median(after) / median(before) - 1)
        require(round(change, 2) == timing["p95_change_percent"], "Latency mismatch")
        if change > 10:
            signals.add(f"{profile}/latency")

    report = classify(record, "hold" if blockers or signals else "pass", blockers, signals,
                      REQUIRED | {"clean_consumer", "privacy_controls", "migration_guidance"})
    report.update(package_verified=package is not None, baseline=record["baseline"])
    return report


def review(record_path=CURRENT, folder=AUDIT, package=None):
    record = json.loads(record_path.read_bytes())
    if type(record["policy"]) is int and record["policy"] == 3:
        return paired_release(record, package)
    if type(record["policy"]) is int and record["policy"] == 2:
        return followup(record, folder, package)
    require(package is None, "Historical review has no package pin")
    return assess(record, *evidence(record, folder))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--record", type=Path, default=CURRENT)
    parser.add_argument("--package", type=Path, help="verify the tested Hex tarball")
    parser.add_argument("--audit", type=Path, default=AUDIT)
    parser.add_argument("--gate", action="store_true", help="require eligibility and the candidate tarball")
    args = parser.parse_args()
    try:
        report = review(args.record, args.audit, args.package)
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
