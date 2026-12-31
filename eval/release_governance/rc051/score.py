"""Compare the two private replays and produce aggregate 0.5.1 evidence."""
import argparse
import json
import sys
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from rc040 import score as paired
from review import latency_alert

DATASETS = (*paired.FROZEN, "gretel")
SIDES = ("before", "after")
ENTITIES = set("credit_card date_time domain email iban ip_address location organization "
               "person phone street_address title url us_ssn".split())


def read(folder, name, dataset):
    if dataset != "gretel":
        return paired.read(folder, name, dataset)
    digest, rows = json.loads((folder / f"{name}-gretel.json").read_bytes())
    if len(rows) != 5000:
        raise ValueError("Incomplete Gretel selection")
    return digest, rows


def compare(old, new):
    result = paired.compare(old, new)
    supported = sum(label in ENTITIES for gold, *_ in old for label, _, _ in gold)
    for side, rows in zip(SIDES, (old, new)):
        if any(label not in ENTITIES for _, found, *_ in rows for label, _, _ in found):
            raise ValueError("Unexpected prediction type")
        counts = paired.counts(rows)
        counts["supported_annotations"] = supported
        counts["supported_f1"] = 2 * counts["exact"] / (counts["predictions"] + supported)
        result[side] = counts
    return result


def accuracy(work):
    # Preserve the previous three-dataset aggregate and its control checks.
    report = paired.aggregate(work)
    inputs = report["inputs"]
    labels = {}
    for name, result in report["profiles"].items():
        totals = [[], []]
        result["datasets"] = {}
        for dataset in (*DATASETS, "controls"):
            runs = []
            for side, total in zip(SIDES, totals):
                digest, rows = read(work / side, name, dataset)
                gold = [r[0] for r in rows]
                if inputs.setdefault(dataset, digest) != digest or labels.setdefault(dataset, gold) != gold:
                    raise ValueError("Different inputs or annotations")
                if name == "fast":
                    key, default = read(work / side, "default", dataset)
                    if key != digest or [r[:3] for r in rows] != [r[:3] for r in default]:
                        raise ValueError("Default differs from Fast")
                if dataset != "controls":
                    total.extend(rows)
                    runs.append(rows)
            if runs:
                result["datasets"][dataset] = compare(*runs)
        result["all"] = compare(*totals)
    report["default_matches_fast"] = {side: sorted(inputs) for side in SIDES}
    return report


def measure(folder, profile):
    timing = paired.measure(folder, profile)
    datasets = {}
    for side in SIDES:
        for pair in (1, 2):
            data = json.loads((folder / f"{profile}-{side}-{pair}.json").read_bytes())
            if set(data["datasets"]) != set(DATASETS):
                raise ValueError("Incomplete timing splits")
            for key, row in data["datasets"].items():
                sample = datasets.setdefault(key, dict(corpus=row["corpus"], documents=64))
                times = row["latency_us"]
                if (sample["corpus"] != row["corpus"] or row["documents"] != 64 or
                        times["count"] != paired.CALLS[profile] // 3):
                    raise ValueError("Timing sample changed")
                values = sample.setdefault(side, dict(p50=[], p95=[]))
                for q in values:
                    values[q].append(times[q])
    for sample in datasets.values():
        for q in ("p50", "p95"):
            a, b = (median(sample[s][q]) for s in SIDES)
            sample[f"{q}_change_percent"] = round(100 * (b / a - 1), 2)
    timing["datasets"] = datasets
    return timing


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    parser.add_argument("--candidate", default="a154a8269d2df25697ded6fd9edf4eafe4d83945")
    args = parser.parse_args()
    paired.BASE = "c1ce1049cce363638db650e7d70640cef5aa7b77"
    paired.RELEASE = args.candidate
    report = accuracy(args.work)
    for name, result in report["profiles"].items():
        result["timing"] = measure(args.work / "timing", name)
        if latency_alert(result["timing"]):
            result["repeat"] = measure(args.work / "repeat", name)
    # Keep the extra Accurate runs separate from the original comparison.
    accurate = report["profiles"]["accurate"]
    accurate["sensitivity"] = measure(args.work / "sensitivity", "accurate")
    if latency_alert(accurate["sensitivity"]):
        accurate["confirm"] = measure(args.work / "confirm", "accurate")
    print(json.dumps(report, indent=2, sort_keys=True))
