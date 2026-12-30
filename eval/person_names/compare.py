"""Compare paired runs without retaining inputs, predictions or document IDs."""
import json
import sys
from collections import Counter
from pathlib import Path
from statistics import median

PROFILES = ("regex_only", "fast", "efficient", "balanced", "accurate")
FROZEN = ("generated_large_template_heldout", "synth_dataset_v2_all", "nemotron_pii_test_subset_all")
COUNTS = dict(zip(FROZEN, (648, 1500, 500)), controls=320, gretel_cues=168)


def covered(ranges):
    return {i for start, end in ranges for i in range(start, end)}


def score(rows):
    tp = predictions = names = full = 0
    for gold, found, ranges, _ in rows:
        expected = Counter(tuple(s) for s in gold if s[0] == "person")
        actual = Counter(tuple(s) for s in found if s[0] == "person")
        tp += sum((expected & actual).values())
        predictions += sum(actual.values())
        names += sum(expected.values())
        masked = covered(ranges)
        full += sum(all(i in masked for i in range(a, b)) for label, a, b in gold if label == "person")
    return dict(exact=tp, false_positive=predictions - tp, missed=names - tp, fully_covered=full,
                precision=round(tp / predictions, 5) if predictions else None,
                recall=round(tp / names, 5), f1=round(2 * tp / (predictions + names), 5))


def compare(before, after):
    if len(before) != len(after) or not before:
        raise ValueError("Different or empty selections")
    changes = Counter(changed_documents=0, lost_exact=0, gained_bytes=0, lost_bytes=0,
                      added_outside=0, removed_outside=0)
    for (gold, old, orig, _), (reference, new, current, _) in zip(before, after):
        if gold != reference:
            raise ValueError("Annotations differ")
        expected = covered((a, b) for _, a, b in gold)
        a, b = covered(orig), covered(current)
        lost = Counter(map(tuple, old)) - Counter(map(tuple, new))
        changes.update(changed_documents=int(old != new or orig != current),
                       lost_exact=sum((lost & Counter(map(tuple, gold))).values()),
                       gained_bytes=len((b - a) & expected), lost_bytes=len((a - b) & expected),
                       added_outside=len((b - a) - expected), removed_outside=len((a - b) - expected))
    return dict(documents=len(before), before=score(before), after=score(after), **changes)


def read(folder, profile, dataset):
    digest, rows = json.loads((folder / f"{profile}-{dataset}.json").read_bytes())
    if len(rows) != COUNTS[dataset]:
        raise ValueError(f"Incomplete {dataset} selection")
    return digest, rows


def timing(folder, profile):
    runs = {
        version: [json.loads((folder / f"{profile}-{version}-{pair}.json").read_bytes())
                  for pair in (1, 2)]
        for version in ("before", "after")
    }
    reference = runs["before"][0]
    output = {}
    keys = ("corpus", "backend", "schedulers", "profile", "documents", "elixir", "otp")
    for version, records in runs.items():
        for record in records:
            if any(reference[k] != record[k] for k in keys):
                raise ValueError("Timing workload or environment changed")
            if record["profile"] != profile or record["documents"] != 192 or record["rows"][0]["callers"] != 1:
                raise ValueError("Unexpected timing configuration")
        rows = [r["rows"][0] for r in records]
        output[version] = {
            key: [row["latency_us"][key] for row in rows] for key in ("p50", "p95")
        }
        output[version]["median_reductions"] = round(median(row["reductions_per_call"] for row in rows))
    output["p95_change_percent"] = round(
        100 * (median(output["after"]["p95"]) / median(output["before"]["p95"]) - 1), 2)
    return output


def main(before, after, timings=None, initial=None):
    output = {}
    hashes = {}
    for profile in PROFILES:
        result = {}
        totals = [[], []]
        for name in (*FROZEN, "controls", "gretel_cues"):
            (a, old), (b, new) = [read(root, profile, name) for root in (before, after)]
            if a != b or hashes.setdefault(name, a) != a:
                raise ValueError("Different input hashes")
            result[name] = compare(old, new)
            if name in FROZEN:
                totals[0].extend(old)
                totals[1].extend(new)
        result["frozen"] = compare(*totals)
        if timings and profile != "regex_only":
            result["redact_us"] = timing(timings, profile)
            if initial:
                result["initial_redact_us"] = timing(initial, profile)
        output[profile] = result
    print(json.dumps(output, indent=2))
    if any(r.get("lost_bytes") or r.get("lost_exact") for p in output.values() for r in p.values()):
        raise SystemExit("Lost annotated bytes or exact matches")


if __name__ == "__main__":
    main(*map(Path, sys.argv[1:]))
