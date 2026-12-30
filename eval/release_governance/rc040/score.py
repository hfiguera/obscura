"""Aggregate paired 0.4.0 runs. Keep all per-document files private."""
import json
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "person_names"))
from compare import FROZEN, PROFILES, compare, covered, read, timing

BASE = "8e7c8631410cd1401cf1af2da69f37b35a1b204f"
RELEASE = "7ed62e6efbaeec33cd9b8176153920f8e2dae329"
CALLS = dict(fast=7680, efficient=960, balanced=192, accurate=192)


def counts(rows):
    labels, exact = Counter(), Counter()
    predictions = full = annotated = masked = outside = 0
    for gold, found, ranges, _ in rows:
        actual = Counter(map(tuple, found))
        expected = Counter(map(tuple, gold))
        labels.update(k for k, _, _ in expected.elements())
        exact.update(k for k, _, _ in (expected & actual).elements())
        predictions += len(found)
        protected = covered(ranges)
        target = covered((a, b) for _, a, b in gold)
        full += sum(protected.issuperset(range(a, b)) for _, a, b in gold)
        annotated += len(target)
        masked += len(target & protected)
        outside += len(protected - target)
    hits, total = sum(exact.values()), sum(labels.values())
    return dict(annotations=total, predictions=predictions, exact=hits, full=full,
                annotated_bytes=annotated, covered_bytes=masked, outside_bytes=outside,
                precision=hits / predictions, recall=hits / total, f1=2 * hits / (total + predictions),
                exact_by_label=dict(exact))


def controls(old, new):
    def hits(rows):
        return {i for i, (gold, _, ranges, _) in enumerate(rows) if not gold and ranges}

    result = compare(old, new)
    result.update(negative_hits=[len(hits(r)) for r in (old, new)],
                  new_negative_hits=len(hits(new) - hits(old)))
    return result


def measure(folder, profile):
    summary = timing(folder, profile)
    for version, revision in (("before", BASE), ("after", RELEASE)):
        for pair in (1, 2):
            data = json.loads((folder / f"{profile}-{version}-{pair}.json").read_bytes())
            row, = data["rows"]
            if data["revision"] != revision or row["latency_us"]["count"] != CALLS[profile]:
                raise ValueError("Unexpected revision or workload")
    summary.update({k: data[k] for k in ("backend", "corpus", "elixir", "otp", "schedulers")})
    return summary


def omitted_profile(work, hashes):
    before, after = [], []
    for name in FROZEN:
        (a, old), (b, new) = [read(work / v, "default", name) for v in ("before", "after")]
        _, fast = read(work / "after", "fast", name)
        if a != b or a != hashes[name] or [r[:3] for r in new] != [r[:3] for r in fast]:
            raise ValueError("Default input mismatch or unexpected Fast output")
        before.extend(old)
        after.extend(new)
    result = compare(before, after)
    result.update(before=counts(before), after=counts(after))
    return result


def aggregate(work):
    hashes, profiles = {}, {}
    for profile in PROFILES:
        before, after = [], []
        for dataset in (*FROZEN, "controls"):
            (a, old), (b, new) = [read(work / v, profile, dataset) for v in ("before", "after")]
            if a != b or hashes.setdefault(dataset, a) != a:
                raise ValueError("Input mismatch")
            if dataset == "controls":
                control = controls(old, new)
            else:
                before.extend(old)
                after.extend(new)
        result = compare(before, after)
        result.update(before=counts(before), after=counts(after), controls=control)
        profiles[profile] = result
    return dict(baseline=BASE, candidate=RELEASE, inputs=hashes, profiles=profiles,
                omitted_profile=omitted_profile(work, hashes))


if __name__ == "__main__":
    work = Path(sys.argv[1])
    report = aggregate(work)
    for p, result in report["profiles"].items():
        result["timing"] = measure(work / "timing", p)
    if (work / "repeat").exists():
        report["fast_followup"] = measure(work / "repeat", "fast")
    print(json.dumps(report, indent=2, sort_keys=True))
