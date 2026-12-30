"""Compare frozen runs, separating real IBAN annotations from mapped BICs."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "person_names"))
from compare import FROZEN, PROFILES, compare, covered, read, timing


def metrics(rows):
    exact = full = partial = total = predictions = 0
    for gold, found, ranges, _ in rows:
        masked = covered(ranges)
        predictions += sum(label == "iban" for label, _, _ in found)
        for label, a, b in gold:
            if label != "iban":
                continue
            total += 1
            exact += [label, a, b] in found
            overlap = len(masked.intersection(range(a, b)))
            full += overlap == b - a
            partial += 0 < overlap < b - a
    return dict(total=total, exact=exact, full=full, partial=partial, extra=predictions - exact)


def run(before, after, timings=None):
    hashes = {}
    for profile in PROFILES:
        paired = ([], [])
        for dataset in (*FROZEN, "controls"):
            (a, old), (b, new) = [read(root, profile, dataset) for root in (before, after)]
            if a != b or hashes.setdefault(dataset, a) != a:
                raise ValueError("Input hashes differ")
            if dataset == "controls":
                if compare(old, new)["changed_documents"]:
                    raise ValueError("Name control changed")
                continue
            # Only Synth has IBAN_CODE. Nemotron maps 25 SWIFT/BIC labels to :iban.
            scores = [metrics(rows) for rows in (old, new)]
            if dataset == "synth_dataset_v2_all":
                print(profile, "IBAN_CODE", *scores)
            elif scores[0] != scores[1]:
                raise ValueError(f"Unexpected IBAN change in {dataset}")
            paired[0].extend(old)
            paired[1].extend(new)

        delta = compare(*paired)
        print({k: v for k, v in delta.items() if k not in ("before", "after")})
        if timings:
            print(timing(timings, profile))


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:]))
