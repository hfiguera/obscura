"""Paired regression check for the hybrid optimizations against a separate Obscura checkout."""
import hashlib
import json
import os
from pathlib import Path
import sys

from bench import CACHE, GRETEL, ROOT, mix
from score import metrics, timing

# Each configuration appears once in every slot, with the pair order reversed.
ORDERS = [
    ["old_off", "old", "new", "new_off"],
    ["new_off", "new", "old", "old_off"],
    ["old", "new_off", "old_off", "new"],
    ["new", "old_off", "new_off", "old"],
]


def main():
    os.umask(0o077)
    os.environ.update(MIX_ENV="test", ERL_FLAGS="+S 6:6")
    CACHE.mkdir(exist_ok=True)
    datasets = json.loads(mix(ROOT, "export", str(GRETEL)))
    data = json.dumps(datasets, sort_keys=True, ensure_ascii=False).encode()
    digest = hashlib.sha256(data).hexdigest()
    prefix = "shared" if "--shared" in sys.argv else "optimization"
    runs = {key: [] for key in ORDERS[0]}
    for i, order in enumerate(ORDERS):
        for key in order:
            path = CACHE / f"{prefix}-{key}-{i}.json"
            if "--score-only" not in sys.argv:
                tree = Path(os.environ["BASELINE"]) if key.startswith("old") else ROOT
                mode = "base" if key.endswith("_off") else "hybrid"
                result = json.loads(mix(tree, mode, "worker", data=data))
                path.write_text(json.dumps(dict(sha256=digest, datasets=result)))
                print(i + 1, key, file=sys.stderr, flush=True)
            run = json.loads(path.read_bytes())
            if run["sha256"] != digest:
                raise ValueError("Input mismatch")
            runs[key].append(run["datasets"])

    report = dict(input_sha256=digest, orders=ORDERS, latency_us={}, datasets={})
    reference = {}
    for key, repetitions in runs.items():
        policy = "deterministic" if key.endswith("_off") else "hybrid"
        report["latency_us"][key] = {}
        for job in ("phone", "fast", "worker", "efficient"):
            trials = []
            for run in repetitions:
                trial = []
                for name, rows in datasets.items():
                    found = run[name][job]
                    spans = [s for _, s in found]
                    expected = reference.setdefault((policy, name), spans)
                    if len(found) != len(rows) or spans != expected:
                        raise ValueError(f"Changed prediction in {key} {name} {job}")
                    trial.extend(found)
                trials.append(trial)
            report["latency_us"][key][job] = timing(trials)

    for name in [*datasets, "all"]:
        names = list(datasets) if name == "all" else [name]
        gold = [set(map(tuple, g)) for k in names for _, g in datasets[k]]
        row = dict(documents=len(gold), annotations=sum(map(len, gold)))
        for policy in ("deterministic", "hybrid"):
            spans = [set(map(tuple, s)) for k in names for s in reference[policy, k]]
            row[policy] = metrics(gold, spans)
        if prefix == "shared" and name != "all":
            row["latency_us"] = {}
            for key, repetitions in runs.items():
                row["latency_us"][key] = {}
                for job in ("phone", "fast", "worker", "efficient"):
                    stats = timing([run[name][job] for run in repetitions])
                    row["latency_us"][key][job] = [stats["mean"], stats["p95"]]
        report["datasets"][name] = row
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
