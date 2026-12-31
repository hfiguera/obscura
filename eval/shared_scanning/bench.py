"""Alternate two compiled checkouts. Cache timings and offsets without source texts."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from math import ceil
from pathlib import Path
from statistics import mean, median

ROOT = Path(__file__).resolve().parents[2]
RUNNER = Path(__file__).with_name("run.exs")
GRETEL = ROOT / ".cache/efficient/gretel/heldout.json"
ORDERS = [["before", "after"], ["after", "before"]] * 3


def mix(tree, *args, data=None):
    return subprocess.check_output(["mix", "run", "--no-compile", str(RUNNER), *args],
                                   cwd=tree, input=data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--score-only", action="store_true")
    parser.add_argument("--reuse", action="store_true",
                        help="use a separate cache for the name and postal comparison")
    args = parser.parse_args()
    cache = ROOT / ".cache" / ("person-postal" if args.reuse else "full-scanning")
    os.umask(0o077)
    os.environ.update(MIX_ENV="test", ERL_FLAGS="+S 6:6")
    cache.mkdir(exist_ok=True)
    datasets = json.loads(mix(ROOT, "export", str(GRETEL)))
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    digest = hashlib.sha256(data).hexdigest()
    runs = {"before": [], "after": []}
    reference = {}
    entities = None
    for i, order in enumerate(ORDERS):
        for key in order:
            path = cache / f"{key}-{i}.json"
            if not args.score_only:
                tree = ROOT if key == "after" else Path(os.environ["BASELINE"])
                trial = json.loads(mix(tree, "measure", data=data))
                path.write_text(json.dumps(dict(input_sha256=digest, **trial)))
            trial = json.loads(path.read_bytes())
            entities = entities or trial["entities"]
            if trial["input_sha256"] != digest or trial["entities"] != entities:
                raise ValueError("Input or entity mismatch")
            for job in ("fast", "efficient"):
                for name, rows in datasets.items():
                    found = trial["jobs"][job][name]
                    result = [(sha, spans) for _, sha, spans in found]
                    if len(found) != len(rows) or reference.setdefault((job, name), result) != result:
                        raise ValueError(f"Result mismatch in {job} {name} {key} {i}")
            runs[key].append(trial["jobs"])
            print(i + 1, key, "verified", file=sys.stderr, flush=True)
    print(json.dumps(report(datasets, runs, entities, digest), indent=2, sort_keys=True))


def latency(trials):
    means = [mean(trial) / 1000 for trial in trials]
    result = {"mean": round(median(means), 3), "means": [round(x, 3) for x in means]}
    for percentile in (50, 95):
        values = [sorted(t)[ceil(len(t) * percentile / 100) - 1] / 1000 for t in trials]
        result[f"p{percentile}"] = round(median(values), 3)
    return result


def accuracy(gold, predictions):
    tp = sum(len(a & b) for a, b in zip(gold, predictions, strict=True))
    fp = sum(map(len, predictions)) - tp
    fn = sum(map(len, gold)) - tp
    return dict(tp=tp, fp=fp, fn=fn, precision=tp/(tp+fp), recall=tp/(tp+fn),
                f1=2*tp/(2*tp+fp+fn))


def report(datasets, runs, entities, digest):
    report = dict(entities=entities, input_sha256=digest, orders=ORDERS, datasets={})
    for name in [*datasets, "all"]:
        names = list(datasets) if name == "all" else [name]
        gold = [{tuple(s) for s in spans if s[0] in entities}
                for n in names for _, spans in datasets[n]]
        row = dict(documents=len(gold), annotations=sum(map(len, gold)))
        for job in ("fast", "efficient"):
            predicted = [set(map(tuple, spans)) for n in names
                         for _, _, spans in runs["before"][0][job][n]]
            row[job] = {"accuracy": accuracy(gold, predicted)}
            for key, repeats in runs.items():
                trials = [[ns for n in names for ns, _, _ in run[job][n]] for run in repeats]
                row[job][key] = latency(trials)
        report["datasets"][name] = row
    return report


if __name__ == "__main__":
    main()
