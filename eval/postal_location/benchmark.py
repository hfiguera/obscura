"""Run from the candidate tree with a separate, compiled v0.5.1 checkout."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "eval" / "shared_scanning"))
sys.path.insert(0, str(ROOT / "eval" / "release_governance"))
from bench import ORDERS, latency, mix
from rc051.score import DATASETS, ENTITIES, SIDES, compare, paired, read

PROFILES = ("fast", "efficient")


def measure(work, trees, data):
    for side, tree in trees.items():
        subprocess.run(["mix", "run", "--no-compile", "eval/person_names/run.exs",
                        str(work / side), *PROFILES], cwd=tree, check=True, stdout=sys.stderr)
    for i, order in enumerate(ORDERS):
        for side in order:
            trial = mix(trees[side], "measure", data=data)
            (work / f"{side}-{i}.json").write_bytes(trial)
            print(i + 1, side, file=sys.stderr, flush=True)


def measure_redaction(work, trees, data):
    runner = Path(__file__).with_name("redact.exs").resolve()
    for i, order in enumerate(ORDERS[:4]):
        for side in order:
            trial = subprocess.check_output(["mix", "run", "--no-compile", str(runner)],
                                            cwd=trees[side], input=data)
            (work / f"redact-{side}-{i}.json").write_bytes(trial)
            print("redact", i + 1, side, file=sys.stderr, flush=True)


def location(rows):
    subset = [([t for t in gold if t[0] == "location"],
               [t for t in found if t[0] == "location"], ranges, us)
              for gold, found, ranges, us in rows]
    result = paired.counts(subset)
    # All entities may contribute protection, so outside bytes only make
    # sense against the complete set of annotations.
    result.pop("outside_bytes")
    result.pop("exact_by_label")
    return result


def summarize(rows, samples):
    result = compare(*rows)
    for side, values, trials in zip(SIDES, rows, samples):
        counts = result[side]
        counts["supported_recall"] = counts["exact"] / counts["supported_annotations"]
        counts["location"] = location(values)
        counts["analysis_us"] = latency(trials)
    return result


def score(work, datasets):
    evidence = json.loads((ROOT / "eval/release_governance/rc051/results.json").read_bytes())
    report = {"entities": sorted(ENTITIES), "orders": ORDERS, "inputs": {}, "profiles": {}}
    times = {}
    redactions = {}
    report["redaction_orders"] = ORDERS[:4]
    for side in SIDES:
        for i in range(4):
            run = json.loads((work / f"redact-{side}-{i}.json").read_bytes())
            if set(run["entities"]) != ENTITIES:
                raise ValueError("Wrong redaction entity set")
            redactions[side, i] = run["jobs"]
    for profile in PROFILES:
        rows = {}
        for name in (*DATASETS, "controls"):
            rows[name] = []
            for side in SIDES:
                digest, values = read(work / side, profile, name)
                if evidence["inputs"][name] != digest:
                    raise ValueError(f"Input mismatch in {name}")
                report["inputs"][name] = digest
                if name != "controls" and [v[0] for v in values] != [r[1] for r in datasets[name]]:
                    raise ValueError(f"Annotation mismatch in {name}")
                rows[name].append(values)
        samples = {}
        for idx, side in enumerate(SIDES):
            for i in range(len(ORDERS)):
                trial = json.loads((work / f"{side}-{i}.json").read_bytes())
                if set(trial["entities"]) != ENTITIES:
                    raise ValueError("Wrong entity set")
                for name in DATASETS:
                    found = trial["jobs"][profile][name]
                    if [r[2] for r in found] != [r[1] for r in rows[name][idx]]:
                        raise ValueError(f"Replay mismatch in {profile} {name} {side} {i}")
                    hashes = [r[1] for r in found]
                    if samples.setdefault((side, name), hashes) != hashes:
                        raise ValueError("Non-deterministic analysis")
                    times[side, i, name] = [r[0] for r in found]
        results = {"controls": paired.controls(*rows["controls"])}
        for name in (*DATASETS, "all"):
            names = DATASETS if name == "all" else [name]
            results[name] = summarize(
                [[row for n in names for row in rows[n][idx]] for idx in range(2)],
                [[[ns for n in names for ns in times[side, i, n]]
                  for i in range(len(ORDERS))] for side in SIDES])
            for side in SIDES:
                trials = [[ns for n in names for ns in redactions[side, i][profile][n]]
                          for i in range(4)]
                if any(len(t) != results[name]["documents"] for t in trials):
                    raise ValueError("Incomplete redaction trial")
                results[name][side]["redact_us"] = latency(trials)
            baseline = evidence["profiles"][profile]
            reference = (baseline if name == "all" else baseline["datasets"])[name]["after"]
            if any(results[name]["before"][k] != v for k, v in reference.items()):
                raise ValueError(f"Release baseline mismatch in {profile} {name}")
        report["profiles"][profile] = results
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("work", type=Path)
    parser.add_argument("--candidate", type=Path, default=ROOT)
    parser.add_argument("--score-only", action="store_true")
    parser.add_argument("--redact-only", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    os.environ.update(MIX_ENV="test", ERL_FLAGS="+S 6:6")
    work = args.work.resolve()
    work.mkdir(exist_ok=True, parents=True)
    trees = {"before": args.baseline.resolve(), "after": args.candidate.resolve()}
    revision = subprocess.check_output(["git", "rev-parse", "v0.5.1^{commit}"], cwd=ROOT).decode().strip()
    if subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=trees["before"]).decode().strip() != revision:
        raise ValueError("Expected v0.5.1 baseline")
    datasets = json.loads(mix(trees["before"], "export", os.environ["OBSCURA_RELEASE_GRETEL"]))
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    if not args.score_only:
        if not args.redact_only:
            measure(work, trees, data)
        measure_redaction(work, trees, data)
    report = score(work, datasets)
    report.update(baseline=revision, input_sha256=hashlib.sha256(data).hexdigest())
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
