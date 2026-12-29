"""Pool the existing frozen benchmark reports and paired performance runs."""
import json
import sys
from collections import Counter
from pathlib import Path
from statistics import median

from score import PROFILES, REVISIONS, check, ratios

CORPUS = "de77de67dcf7ad50923f3ef68f1b6f7c0ea0305197b1125c444701abf1081b9b"


def development(folder, revisions=REVISIONS):
    reports = {}
    reference = None
    for version, sha in revisions.items():
        inputs = []
        for name in ("detection_error_analysis", "redaction_coverage"):
            run = json.loads((folder / f"{name}-{version}.json").read_bytes())
            check(run["source_revision"] == sha)
            manifest = [run[key] for key in ("datasets", "elixir", "otp", "architecture")]
            reference = reference or manifest
            check(manifest == reference and set(run["profiles"]) == set(PROFILES))
            inputs.append(run["profiles"])
        reports[version] = {p: pool(*(r[p]["results"] for r in inputs)) for p in PROFILES}

    checks = {}
    for p in PROFILES:
        a, b = (reports[v][p] for v in ("tag", "main"))
        checks[p] = dict(coverage=b["full"] >= a["full"],
                         precision=b["common_precision"] >= a["common_precision"])
    return {**reports, "checks": checks, "selections": {
        name: data["selection_sha256"] for name, data in reference[0].items()}}


def pool(detection, coverage):
    check(detection.keys() == coverage.keys())
    counts = Counter()
    for name, d in detection.items():
        c = coverage[name]
        check(c["documents"] == d["documents"] and c["total"]["total"] == d["annotations"])
        # Pre-conflict candidates can cover more than the public tag redactor.
        # Keep that diagnostic separate throughout, even when the totals agree.
        counts["diagnostic_full"] += sum(o.get("fully_covered", 0) for o in d["outcomes"].values())
        counts["diagnostic_uncovered"] += d["uncovered_bytes"]
        inside = c["replaced_bytes"] - c["replaced_bytes_outside_annotations"]
        check(0 <= inside <= d["annotated_bytes"])
        for outcome, states in d["outcomes"].items():
            counts[outcome] += sum(states.values())
        common = c["common_precision"]
        counts.update(documents=d["documents"], annotations=d["annotations"],
                      predictions=d["predictions"], full=c["total"]["fully_covered"],
                      partial=c["total"]["partially_covered"], exposed=c["total"]["exposed"],
                      outside=c["replaced_bytes_outside_annotations"], uncovered=d["annotated_bytes"] - inside,
                      common_exact=common["true_positives"], common_predictions=common["total_predicted_spans"])
    check(counts["documents"] == 2648 and counts["annotations"] == 8933)
    counts["supported"] = counts["annotations"] - counts["unsupported"]
    return {**counts, **ratios(counts), "common_precision": counts["common_exact"] / counts["common_predictions"]}


def performance(folder, profile, revisions=REVISIONS):
    environment = None
    result = {}
    for version, sha in revisions.items():
        rows = []
        for i in range(1, 5):
            run = json.loads((folder / f"{profile}-{version}-{i}.json").read_bytes())
            check(run["profile"] == profile and run["revision"] == sha)
            check(run["corpus"] == CORPUS and run["documents"] == 192)
            config = {k: run[k] for k in ("backend", "elixir", "otp", "schedulers")}
            environment = environment or config
            check(config == environment)
            row, = run["rows"]
            check(row["callers"] == 1 and row["samples"] > 0)
            expected = {"fast": 7680, "efficient": 960, "balanced": 192, "accurate": 192}
            check(row["latency_us"]["count"] == expected[profile])
            rows.append(row)
        check(len({r["items"] for r in rows}) == 1)
        summary = {k: [r["latency_us"][k] for r in rows] for k in ("p50", "p95")}
        summary.update(requests_per_second=median(r["requests_per_second"] for r in rows),
                       rss_peak_bytes=median(r["rss_bytes"]["peak"] for r in rows),
                       beam_peak_bytes=median(r["beam_bytes"]["peak"] for r in rows))
        for key in ("gpu_peak_bytes", "native_peak_bytes"):
            if rows[0][key] is not None:
                summary[key] = median(r[key] for r in rows)
        result[version] = summary
    delta = median(result["main"]["p95"]) / median(result["tag"]["p95"]) - 1
    return {**result, **environment, "p95_change": delta, "review": delta > 0.10}


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    print(json.dumps(dict(revisions=REVISIONS, development=development(folder), corpus=CORPUS,
                          performance={p: performance(folder, p) for p in PROFILES}),
                     indent=2, sort_keys=True))
