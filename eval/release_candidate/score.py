"""Compare two complete release runs without publishing document-level data."""
import hashlib
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

SAMPLE = "582bc2a9e2d88fedf688213a9e2677e94f44cf3b1e60b0e686c6259087d61a98"
REVISIONS = {"tag": "95c0290f29ed2846d81e5ffe8006182e0b29ff19",
             "main": "7af1853f9cc810e9c7d3d842505a22ccbe4a1d24"}
PROFILES = ("fast", "efficient", "balanced", "accurate")
LABELS = {"credit_card", "date_time", "email", "ip_address", "location",
          "person", "phone", "us_ssn"}


def check(condition):
    if not condition:
        raise ValueError("Incomplete or incompatible evaluation inputs")


def covered(ranges, size):
    result = set()
    for start, end in ranges:
        check(0 <= start < end <= size)
        result.update(range(start, end))
    return result


def ratios(counts):
    tp, n, gold = (counts[k] for k in ("exact", "predictions", "supported"))
    return dict(precision=tp / n if n else 0, recall=tp / gold if gold else 0,
                f1=2 * tp / (gold + n) if gold + n else 0)


def observe(gold, observation, size, annotated, stats, labels):
    predictions, ranges = observation
    protected = covered(ranges, size)
    remaining = set(map(tuple, gold))
    outside = protected - annotated
    for label, i, j in predictions:
        check(0 <= i < j <= size)
        if label in LABELS:
            match = (label, i, j) in remaining
            remaining.discard((label, i, j))
            stats.update(predictions=1, exact=int(match))
            labels[label].update(predictions=1, exact=int(match))
            if annotated.isdisjoint(range(i, j)):
                labels[label]["no_gold_overlap"] += 1
        if label in LABELS or label == "street_address":
            labels[label]["outside_under_prediction"] += len(outside.intersection(range(i, j)))
    for label, i, j in gold:
        span = set(range(i, j))
        state = "full" if span <= protected else "partial" if span & protected else "exposed"
        stats[state] += 1
        labels[label][state] += 1
        stats["supported"] += label in LABELS
    stats.update(outside=len(outside), uncovered=len(annotated - protected),
                 documents_with_gaps=int(not annotated <= protected))
    return protected & annotated


def compare(rows, before, after):
    stats = {v: Counter() for v in REVISIONS}
    labels = {v: defaultdict(Counter) for v in REVISIONS}
    changes = Counter()
    lost_by_label = Counter()
    for (text, gold), old, new in zip(rows, before, after, strict=True):
        size = len(text.encode())
        annotated = covered(((i, j) for _, i, j in gold), size)
        a, b = [observe(gold, output, size, annotated, stats[v], labels[v])
                for v, output in (("tag", old), ("main", new))]
        lost = a - b
        changes.update(input_bytes=size, annotated_bytes=len(annotated),
                       newly_exposed=len(lost), newly_protected=len(b - a),
                       documents_with_losses=int(bool(lost)))
        for label, i, j in gold:
            if lost.intersection(range(i, j)):
                lost_by_label[label] += 1

    for v in REVISIONS:
        stats[v] = {**stats[v], **ratios(stats[v]), "by_label": labels[v]}
    a, b = stats.values()
    gates = dict(no_losses=changes["newly_exposed"] == 0,
                 precision=b["precision"] >= a["precision"], recall=b["recall"] >= a["recall"],
                 outside=100 * (b["outside"] - a["outside"]) <= changes["input_bytes"])
    return {**stats, **changes, "annotations_with_losses": lost_by_label, "checks": gates}


def score(sample, old_path, new_path):
    data = sample.read_bytes()
    check(hashlib.sha256(data).hexdigest() == SAMPLE)
    rows = json.loads(data)
    runs = {}
    for key, path in (("tag", old_path), ("main", new_path)):
        run = json.loads(path.read_bytes())
        check(run["revision"] == REVISIONS[key] and run["sample"] == SAMPLE)
        check(set(run["profiles"]) == set(PROFILES))
        runs[key] = run["profiles"]
    profiles = {p: compare(rows, runs["tag"][p], runs["main"][p]) for p in PROFILES}
    return dict(sample=SAMPLE, revisions=REVISIONS, documents=len(rows), profiles=profiles,
                passed=all(all(r["checks"].values()) for r in profiles.values()))


if __name__ == "__main__":
    result = score(*map(Path, sys.argv[1:]))
    print(json.dumps(result, indent=2, sort_keys=True))
    sys.exit(0 if result["passed"] else 1)
