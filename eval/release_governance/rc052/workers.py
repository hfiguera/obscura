"""Full-corpus checks and worker timings for two compiled Obscura checkouts."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent
POSTAL = HERE.parents[1] / "postal_location"
sys.path.insert(0, str(POSTAL))
from benchmark import DATASETS, ENTITIES, PROFILES, SIDES, latency, mix

MODES = ("cold", "warm")
ROUNDS = {"verify": 1, "verify_many": 1, "redact": 6, "many": 4}
CHECKS = {"verify": "output_sha256", "verify_many": "many_sha256"}


def collect(work, trees, data, phase):
    for action, rounds in ROUNDS.items():
        if (phase == "verify") != (action in CHECKS):
            continue
        for i in range(rounds):
            for side in (SIDES if i % 2 == 0 else reversed(SIDES)):
                cmd = ["mix", "run", "--no-compile", str(POSTAL / "workers/run.exs"),
                       action, MODES[(i // 2) % 2]]
                raw = subprocess.check_output(cmd, input=data, cwd=trees[side])
                json.loads(raw)
                (work / f"{action}-{i}-{side}.json").write_bytes(raw)
                print(action, i + 1, side, flush=True)


def summarize(work, datasets, reference):
    samples = {}
    for action, rounds in ROUNDS.items():
        for i in range(rounds):
            for side in SIDES:
                row = json.loads((work / f"{action}-{i}-{side}.json").read_bytes())
                if set(row["entities"]) != ENTITIES or any(row["prep_ns"].values()):
                    raise ValueError("Unexpected entities or ingestion mode")
                for profile in PROFILES:
                    for ds in DATASETS:
                        for mode in MODES:
                            series = row["jobs"][profile][ds][mode]
                            size = len(datasets[ds])
                            if action == "verify_many":
                                series = [h for group in series for h in group]
                            if len(series) != ((size + 31) // 32 if action == "many" else size):
                                raise ValueError("Incomplete worker replay")
                            if action not in CHECKS and any(type(t) != int or t <= 0 for t in series):
                                raise ValueError("Invalid timing sample")
                            samples[action, i, side, profile, ds, mode] = series

    report = {}
    for profile in PROFILES:
        report[profile] = {}
        for ds in (*DATASETS, "all"):
            names = DATASETS if ds == "all" else [ds]
            count = sum(len(datasets[d]) for d in names)
            result = report[profile][ds] = {"documents": count}
            for side, key in zip(SIDES, ("release", "new")):
                stats = result[side] = {}
                for action, rounds in ROUNDS.items():
                    runs = {m: [[x for d in names for x in samples[action, i, side, profile, d, m]]
                                for i in range(rounds)] for m in MODES}
                    if action in CHECKS:
                        digest = hashlib.sha256("".join(runs["cold"][0]).encode()).hexdigest()
                        field = CHECKS[action]
                        if (runs["cold"] != runs["warm"] or
                                digest != reference["profiles"][profile][ds][field][key]):
                            raise ValueError(f"Output mismatch {profile} {ds} {side} {action}")
                        stats[field] = digest
                    else:
                        stats[action] = {}
                        for mode, trials in runs.items():
                            per_doc = median(map(sum, trials)) / 1000 / count
                            stats[action][mode] = dict(latency(trials), calls=len(trials[0]),
                                                       us_per_doc=round(per_doc, 3))
    return dict(input_sha256=reference["input_sha256"], entities=sorted(ENTITIES),
                rounds=ROUNDS, profiles=report)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("verify", "time", "score"))
    for arg in ("work", "before", "after"):
        parser.add_argument(arg, type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    trees = {s: getattr(args, s) for s in SIDES}
    datasets = json.loads(mix(args.before, "export", os.environ["OBSCURA_RELEASE_GRETEL"]))
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    reference = json.loads((POSTAL / "detach/results.json").read_bytes())
    if hashlib.sha256(data).hexdigest() != reference["input_sha256"]:
        raise ValueError("Frozen inputs changed")
    if args.phase == "score":
        print(json.dumps(summarize(args.work, datasets, reference), indent=2, sort_keys=True))
    else:
        collect(args.work, trees, data, args.phase)
