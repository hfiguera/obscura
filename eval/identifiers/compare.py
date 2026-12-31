"""Compare exact detections and actual replacement ranges. Print aggregates only."""
import hashlib
import json
from collections import Counter
from pathlib import Path
from statistics import mean, median
import sys


def covered(ranges):
    return {i for a, b in ranges for i in range(a, b)}


def compare(samples, before, after):
    counts = {"before": Counter(), "after": Counter()}
    changes = Counter()
    for sample, old, new in zip(samples, before, after, strict=True):
        assert sample["id"] == old[0] == new[0]
        gold = {(s["entity"], s["byte_start"], s["byte_end"]) for s in sample["expected"]}
        annotated = covered((a, b) for _, a, b in gold)
        matches = [set(map(tuple, row[1])) for row in (old, new)]
        masks = [covered(row[2]) for row in (old, new)]
        for counter, found, mask in zip(counts.values(), matches, masks):
            counter.update(tp=len(found & gold), fp=len(found - gold), fn=len(gold - found))
            for entity in ("email", "us_ssn", "phone"):
                counter[entity + "_tp"] += sum(t == entity for t, _, _ in found & gold)
                counter[entity + "_fp"] += sum(t == entity for t, _, _ in found - gold)
                counter[entity + "_fn"] += sum(t == entity for t, _, _ in gold - found)
            for _, a, b in gold:
                n = len(mask.intersection(range(a, b)))
                counter["full" if n == b - a else "partial" if n else "exposed"] += 1
            counter["outside_bytes"] += len(mask - annotated)
            counter["missed_bytes"] += len(annotated - mask)
        changes.update(
            gained_exact=len((matches[1] - matches[0]) & gold),
            lost_exact=len((matches[0] - matches[1]) & gold),
            newly_protected_bytes=len((masks[1] - masks[0]) & annotated),
            newly_exposed_bytes=len((masks[0] - masks[1]) & annotated),
            extra_outside_bytes=len(masks[1] - masks[0] - annotated),
            restored_outside_bytes=len(masks[0] - masks[1] - annotated),
        )
    for c in counts.values():
        c.update(precision=c["tp"] / (c["tp"] + c["fp"]),
                 recall=c["tp"] / (c["tp"] + c["fn"]),
                 f1=2 * c["tp"] / (2 * c["tp"] + c["fp"] + c["fn"]))
    return dict(counts, changes=changes)


def timings(runs):
    rows = []
    for run in runs:
        assert len(run) == 5000
        ms = sorted(ns / 1e6 for ns in run)
        rows.append(dict(mean=mean(ms), p50=ms[2499], p95=ms[4749]))
    return {"runs_ms": rows, "median_ms": {k: median(row[k] for row in rows) for k in rows[0]}}


def main():
    source, folder = map(Path, sys.argv[1:3])
    data = source.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    samples = json.loads(data)
    report = dict(input_sha256=digest, documents=len(samples))
    for profile in ("fast", "efficient"):
        def load(name):
            obj = json.loads((folder / name).read_bytes())
            assert obj["input"] == digest and obj["profile"] == profile
            return obj

        versions = ("before", "after")
        accuracy = {v: load(f"{v}-{profile}.json") for v in versions}
        result = compare(samples, *(accuracy[v]["result"] for v in versions))
        result["email_controls"] = {v: accuracy[v]["emails"] for v in versions}
        if "--time" in sys.argv:
            result["time"] = {
                v: timings([load(f"{v}-{profile}-{i}.json")["result"] for i in range(1, 5)])
                for v in versions
            }
        report[profile] = result
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
