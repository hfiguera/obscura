"""Score the private release replay. Emit aggregate evidence only."""
import argparse
import json
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from rc051.score import DATASETS, SIDES, accuracy, measure, paired, read
from review import latency_alert
from workers import PROFILES
from benchmark import location

BASE = "15c957f100e2fecc301a6ce831875f6531f82e24"


def changes(old, new):
    added, removed, overlap = Counter(), Counter(), Counter()
    outside = 0
    for (gold, a, before, _), (_, b, after, _) in zip(old, new, strict=True):
        if a == b and before == after:
            continue
        extra = paired.covered(after) - paired.covered(before)
        outside += bool(extra - paired.covered((i, j) for _, i, j in gold))
        left, right = Counter(map(tuple, a)), Counter(map(tuple, b))
        removed.update(t for t, _, _ in (left - right).elements())
        for label, start, end in (right - left).elements():
            added[label] += 1
            if [label, start, end] in gold:
                overlap["exact"] += 1
            elif any(i < end and j > start for _, i, j in gold):
                overlap["other_overlap"] += 1
            else:
                overlap["no_overlap"] += 1
    return dict(added=added, removed=removed, added_by_overlap=overlap,
                documents_with_extra_outside=outside)


def evaluate(work):
    report = accuracy(work)
    for name in PROFILES:
        result = report["profiles"][name]
        totals = [[], []]
        for ds in (*DATASETS, "all"):
            sample = result["all"] if ds == "all" else result["datasets"][ds]
            runs = totals if ds == "all" else [read(work / s, name, ds)[1] for s in SIDES]
            for side, rows, total in zip(SIDES, runs, totals):
                sample[side]["location"] = location(rows)
                if ds != "all":
                    total.extend(rows)
            sample["edits"] = changes(*runs)
            sample["prediction_changes"] = sum(a[1] != b[1] for a, b in zip(*runs))
            sample["range_changes"] = sum(a[2] != b[2] for a, b in zip(*runs))
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    parser.add_argument("--candidate", required=True)
    parser.add_argument("--alerts", action="store_true")
    args = parser.parse_args()
    paired.BASE = BASE
    paired.RELEASE = args.candidate
    if args.alerts:
        for name in paired.PROFILES:
            if latency_alert(measure(args.work / "timing", name)):
                print(name)
    else:
        result = evaluate(args.work)
        for name, row in result["profiles"].items():
            row["timing"] = measure(args.work / "timing", name)
            if latency_alert(row["timing"]):
                row["repeat"] = measure(args.work / "repeat", name)
        print(json.dumps(result, indent=2, sort_keys=True))
