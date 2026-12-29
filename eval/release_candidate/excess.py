"""Partition changes in outside-label replacement bytes on a release replay."""
import hashlib
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

from score import LABELS, PROFILES, SAMPLE, check, compare, covered

REPORT_LABELS = LABELS | {"street_address", "title", "organization", "domain", "url"}


def partition(delta, predictions, size):
    """Count each changed byte once, even under overlapping predictions."""
    labels = defaultdict(set)
    for label, start, end in predictions:
        check(0 <= start < end <= size)
        for pos in delta.intersection(range(start, end)):
            labels[pos].add(label)

    counts = Counter()
    for pos in delta:
        matches = labels[pos]
        if not matches:
            counts["no_prediction"] += 1
        elif len(matches) > 1:
            counts["multiple_labels"] += 1
        else:
            label, = matches
            counts[label if label in REPORT_LABELS else "other"] += 1
    return counts


def breakdown(rows, before, after):
    added, removed = Counter(), Counter()
    changed = 0
    for (text, gold), (old, old_ranges), (new, new_ranges) in zip(rows, before, after, strict=True):
        size = len(text.encode())
        annotated = covered(((i, j) for _, i, j in gold), size)
        a = covered(old_ranges, size) - annotated
        b = covered(new_ranges, size) - annotated
        changed += a != b
        added.update(partition(b - a, new, size))
        removed.update(partition(a - b, old, size))
    return dict(documents_changed=changed, added=added, removed=removed)


def replay(sample, before, after):
    data = sample.read_bytes()
    check(hashlib.sha256(data).hexdigest() == SAMPLE)
    rows = json.loads(data)
    left, right = (json.loads(path.read_bytes()) for path in (before, after))
    for run in (left, right):
        check(run["sample"] == SAMPLE and set(run["profiles"]) == set(PROFILES))
        check(re.fullmatch("[0-9a-f]{40}", run["revision"]))

    profiles = {}
    for profile in PROFILES:
        a, b = (run["profiles"][profile] for run in (left, right))
        measures = compare(rows, a, b)
        change = breakdown(rows, a, b)
        net = sum(change["added"].values()) - sum(change["removed"].values())
        check(net == measures["main"]["outside"] - measures["tag"]["outside"])
        profiles[profile] = dict(outside_change=change, checks=measures["checks"],
                                 newly_exposed=measures["newly_exposed"],
                                 newly_protected=measures["newly_protected"],
                                 before=measures["tag"], after=measures["main"])
    return dict(sample=SAMPLE, before=left["revision"], after=right["revision"], profiles=profiles)


if __name__ == "__main__":
    print(json.dumps(replay(*map(Path, sys.argv[1:])), indent=2, sort_keys=True))
