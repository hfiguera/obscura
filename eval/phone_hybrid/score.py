"""Compare phone ranges using exact UTF-8 byte offsets, with aggregate output only."""
import hashlib
import json
import os
from math import ceil
from statistics import mean, median

from bench import CACHE, GRETEL, ROOT, mix


def byte_set(spans):
    return {i for a, b in spans for i in range(a, b)}


def metrics(labels, spans):
    tp = fp = fn = full = partial = exposed = 0
    for gold, found in zip(labels, spans, strict=True):
        tp += len(found & gold)
        fp += len(found - gold)
        fn += len(gold - found)
        covered = byte_set(found)
        for a, b in gold:
            count = len(covered.intersection(range(a, b)))
            if count == b - a:
                full += 1
            elif count:
                partial += 1
            else:
                exposed += 1
    return dict(tp=tp, fp=fp, fn=fn, precision=tp/(tp+fp), recall=tp/(tp+fn),
                f1=2*tp/(2*tp+fp+fn), full=full, partial=partial, exposed=exposed)


def changes(labels, base, hybrid):
    gains = losses = added = removed = outside = 0
    for gold, old, new in zip(labels, base, hybrid, strict=True):
        gains += len((new - old) & gold)
        losses += len((old - new) & gold)
        g, o, n = map(byte_set, (gold, old, new))
        added += len((n - o) & g)
        removed += len((o - n) & g)
        outside += len(n - o - g)
    return dict(gained=gains, lost=losses, added_gold_bytes=added,
                lost_gold_bytes=removed, new_outside_bytes=outside)


def timing(runs):
    stats = []
    for run in runs:
        samples = sorted(ns / 1000 for ns, _ in run)
        stats.append(dict(mean=mean(samples), p50=samples[ceil(len(samples)*0.5)-1],
                          p95=samples[ceil(len(samples)*0.95)-1]))
    summary = {key: round(median(row[key] for row in stats), 3) for key in stats[0]}
    summary["mean_by_run"] = [round(row["mean"], 3) for row in stats]
    return summary


def main():
    os.environ.update(MIX_ENV="test", ERL_FLAGS="+S 6:6")
    datasets = json.loads(mix(ROOT, "export", str(GRETEL)))
    data = json.dumps(datasets, sort_keys=True, ensure_ascii=False).encode()
    digest = hashlib.sha256(data).hexdigest()
    repeats = {"base": 4, "hybrid": 4, "presidio": 3}
    runs = {}
    for version, count in repeats.items():
        group = []
        for i in range(1, count+1):
            result = json.loads((CACHE / f"{version}-{i}.json").read_bytes())
            assert result["sha256"] == digest
            group.append(result["datasets"])
        runs[version] = group

    report = dict(input_sha256=digest, repetitions=repeats, datasets={})
    for name in [*datasets, "all"]:
        keys = [name] if name != "all" else list(datasets)
        gold = [set(map(tuple, g)) for k in keys for _, g in datasets[k]]
        row = dict(documents=len(gold), annotations=sum(map(len, gold)), latency_us={})
        predictions = {}
        for version, group in runs.items():
            for job in group[0][keys[0]]:
                trials = [[item for k in keys for item in run[k][job]] for run in group]
                spans = [[set(map(tuple, found)) for _, found in trial] for trial in trials]
                assert all(s == spans[0] for s in spans)
                # Collapse scores only if both profiles and the isolated recognizer agree.
                reference = predictions.setdefault(version, spans[0])
                assert reference == spans[0]
                row["latency_us"][version + "_" + job] = timing(trials)
            row[version] = metrics(gold, predictions[version])
        row["changes"] = changes(gold, predictions["base"], predictions["hybrid"])
        report["datasets"][name] = row
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
