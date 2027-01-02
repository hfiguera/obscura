"""Validate and summarize the existing benchmark and privacy outputs."""
import json
import sys
from pathlib import Path

from audit import HERE, MANIFEST, PROFILES, check
from benchmarks import CORPUS, development, performance


def privacy(folder):
    def read(file):
        report = json.loads((folder / file).read_bytes())
        check(set(report["profiles"]) == set(PROFILES))
        return report

    ops, hold, independent = map(read, ("ops.json", "hold.json", "independent.json"))
    check(ops["source_revision"] == hold["source_revision"] == MANIFEST["revisions"]["main"])
    check(ops["protocol"] == "operator_privacy_v5" and hold["protocol"] == "privacy_holdout_v2")
    check(hold["seed"] == 80391 and hold["corpus"] ==
          "AA04AC8A7290BA9F7C59CF67BDB990E675FF166D210929799D7F60EC6FC40890")
    check(independent["corpus"] == "5191c1765337c894c629cf2922f60b4f51d76f8f5d442d15b03285ab838a3e66")
    check(independent["main"] == "0d324087a621bebbc9bfbee163bdcf0222695e37")
    check(independent["prior"] == "c7061ec11150c92d2c8feb06eee727f2076198c9")
    check(independent["documents"] == 512 and independent["probes_per_profile"] == 64)
    check(ops["supplied"]["total"] == 108)
    result = {"supplied": ops["supplied"]["passed"], "documents": independent["documents"]}
    checks = {"supplied": result["supplied"] == 108, "independent": independent["independent_checks_passed"]}
    for p in PROFILES:
        op, generated, probe = (r["profiles"][p] for r in (ops, hold, independent))
        check(op["total"] == 779 and generated["total"] == len(generated["cases"]) == 352)
        checks[p] = (op["passed"] == 779 and generated["passed"] == 352 and
                     not generated["regressions"] and probe["probe_failures"] == 0 and
                     probe["lost_vs_main"] == probe["lost_vs_prior"] == 0)
        result[p] = dict(operator_passed=op["passed"], generated_passed=generated["passed"],
                         probes_passed=64 - probe["probe_failures"], lost_vs_main=probe["lost_vs_main"],
                         lost_vs_prior=probe["lost_vs_prior"])
    return dict(**result, checks=checks)


def check_runtimes(folder):
    # The audit compares frozen revisions. Match the backend in the pinned
    # release evidence even when the current development backend changes.
    reference = json.loads((HERE.parent / "release_candidate/benchmarks.json").read_bytes())
    expected = reference["performance"]["balanced"]["backend"]["primary"]["backend"]
    baseline = None
    for name, protocol in [("detection_error_analysis", "detection_error_analysis_v1"),
                           ("redaction_coverage", "default_redaction_coverage_v1")]:
        for version in ("tag", "main"):
            run = json.loads((folder / f"{name}-{version}.json").read_bytes())
            check(run["protocol"] == protocol)
            engines = {p: run["profiles"][p]["runtime"] for p in PROFILES}
            if baseline is None:
                baseline = engines
            check(engines == baseline)
            for p in ("balanced", "accurate"):
                check(engines[p])
                for model in engines[p].values():
                    check(model["backend"] == dict(actual_backend=expected, actual_device="gpu",
                                                   fallback_occurred=False))


def controls(folder):
    revisions = MANIFEST["revisions"]
    check_runtimes(folder)
    dev = development(folder, revisions)
    reference = json.loads((HERE.parent / "release_candidate/benchmarks.json").read_bytes())
    check(dev["selections"] == reference["development"]["selections"])
    perf = {p: performance(folder, p, revisions) for p in PROFILES}
    check(all(r["schedulers"] == 6 for r in perf.values()))
    priv = privacy(folder)
    failed = [f"{p}/{k}" for p, row in dev["checks"].items() for k, ok in row.items() if not ok]
    failed.extend(f"privacy/{k}" for k, ok in priv["checks"].items() if not ok)
    return dict(revisions=revisions, development=dev, performance=perf, corpus=CORPUS,
                privacy=priv, failed_checks=failed, latency_review=[p for p in PROFILES if perf[p]["review"]])


if __name__ == "__main__":
    result = controls(Path(sys.argv[1]))
    print(json.dumps(result, indent=2, sort_keys=True))
    sys.exit(1 if result["failed_checks"] or result["latency_review"] else 0)
