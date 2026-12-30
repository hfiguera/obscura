"""Compare paired runs against independently classified card annotations."""
import json
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "person_names"))
from compare import FROZEN, PROFILES, compare, covered, read, timing


def cards(rows, labels):
    counts = Counter()
    for (gold, found, ranges, _), categories in zip(rows, labels, strict=True):
        spans = [s for s in gold if s[0] == "credit_card"]
        masked = covered(ranges)
        for span, category in zip(spans, categories, strict=True):
            counts[category] += 1
            counts[category + "_exact"] += span in found
            counts[category + "_covered"] += masked.issuperset(range(*span[1:]))
        counts["unmatched"] += sum(s[0] == "credit_card" and s not in gold for s in found)
    return dict(counts)


def run(before, after, labels_file, timings=None):
    labels = json.loads(labels_file.read_bytes())
    for profile in PROFILES:
        paired = ([], [])
        categories = []
        for dataset in (*FROZEN, "controls"):
            (a, old), (b, new) = [read(root, profile, dataset) for root in (before, after)]
            if a != b:
                raise ValueError("Different inputs")
            if dataset == "controls":
                if compare(old, new)["changed_documents"]:
                    raise ValueError("Name controls changed")
                continue
            digest, rows = labels[dataset]
            if a != digest:
                raise ValueError("Annotation input differs")
            categories.extend(rows)
            paired[0].extend(old)
            paired[1].extend(new)

        delta = compare(*paired)
        print(profile, {k: v for k, v in delta.items() if k not in ("before", "after")})
        for rows in paired:
            print(cards(rows, categories))
        if timings:
            print(timing(timings, profile))


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:]))
