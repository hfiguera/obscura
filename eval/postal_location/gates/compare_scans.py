"""Compare the release, original postal branch and optimized checkout."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from benchmark import (DATASETS, ENTITIES, PROFILES, compare, latency, location,
                       mix, paired, read)

VERSIONS = ("release", "original", "new")
# Each version runs twice in each position. Analysis uses the first Latin square.
ORDERS = [VERSIONS, ("original", "new", "release"), ("new", "release", "original")]
ORDERS += [tuple(reversed(x)) for x in ORDERS]
TRIALS = {"redact": ORDERS, "analyze": ORDERS[:3], "stream": ORDERS[:3]}


def capture(trees, work):
    for version, tree in trees.items():
        subprocess.run(["mix", "run", "--no-compile", "eval/person_names/run.exs",
                        str(work / version), *PROFILES], cwd=tree, check=True, stdout=sys.stderr)


def controls(trees):
    return {v: json.loads(subprocess.check_output(
        ["mix", "run", "--no-compile", str(HERE / "controls.exs")], cwd=tree))
        for v, tree in trees.items()}


def time_runs(trees, work, data, trials=TRIALS):
    for mode, orders in trials.items():
        for i, order in enumerate(orders):
            for version in order:
                tree = trees[version]
                if mode in ("redact", "stream"):
                    args = ["analyze"] if mode == "stream" else []
                    result = subprocess.check_output(
                        ["mix", "run", "--no-compile", str(HERE.parent / "redact.exs"), *args],
                        cwd=tree, input=data)
                else:
                    result = mix(tree, "measure", data=data)
                (work / f"{mode}-{i}-{version}.json").write_bytes(result)
                print(mode, i+1, version, file=sys.stderr, flush=True)


def accuracy(work, datasets, profile, reference):
    rows = {}
    for version in VERSIONS:
        for ds in (*DATASETS, "controls"):
            digest, values = read(work / version, profile, ds)
            if digest != reference["inputs"][ds]:
                raise ValueError(f"Unexpected {ds} input")
            if ds != "controls" and [r[0] for r in values] != [r[1] for r in datasets[ds]]:
                raise ValueError(f"Gold mismatch in {ds}")
            rows[version, ds] = values
        rows[version, "all"] = [r for ds in DATASETS for r in rows[version, ds]]
    return rows


def timings(work, rows, profile):
    samples, digests = {}, {}
    for mode, orders in TRIALS.items():
        for i, order in enumerate(orders):
            for version in order:
                run = json.loads((work / f"{mode}-{i}-{version}.json").read_bytes())
                if set(run["entities"]) != ENTITIES:
                    raise ValueError("Entity mismatch")
                for ds in DATASETS:
                    job = run["jobs"][profile][ds]
                    expected = rows[version, ds]
                    if len(job) != len(expected):
                        raise ValueError("Incomplete trial")
                    if mode == "analyze":
                        if [r[2] for r in job] != [r[1] for r in expected]:
                            raise ValueError(f"Prediction mismatch for {version} {profile} {ds}")
                        hashes = [r[1] for r in job]
                        if digests.setdefault((version, ds), hashes) != hashes:
                            raise ValueError("Unstable result digest")
                        job = [r[0] for r in job]
                    samples[mode, version, i, ds] = job
    return samples, digests


def changes(old, new):
    stats = paired.compare(old, new)
    del stats["before"], stats["after"]
    stats["prediction_changes"] = sum(a[1] != b[1] for a, b in zip(old, new))
    stats["range_changes"] = sum(a[2] != b[2] for a, b in zip(old, new))
    return stats


def score(work, datasets):
    reference = json.loads((HERE.parent / "results.json").read_bytes())
    report = dict(inputs=reference["inputs"], orders=TRIALS, entities=sorted(ENTITIES), profiles={})
    for profile in PROFILES:
        rows = accuracy(work, datasets, profile, reference)
        samples, digests = timings(work, rows, profile)
        result = {}
        for ds in (*DATASETS, "all"):
            names = DATASETS if ds == "all" else [ds]
            stats = {}
            for version in VERSIONS:
                values = rows[version, ds]
                counts = paired.counts(values)
                supported = sum(t in ENTITIES for g, *_ in values for t, _, _ in g)
                counts.update(supported_annotations=supported,
                              supported_f1=2 * counts["exact"] / (counts["predictions"] + supported),
                              supported_recall=counts["exact"] / supported,
                              location=location(values))
                if version != "new":
                    side = "before" if version == "release" else "after"
                    published = reference["profiles"][profile][ds][side]
                    if any(published[k] != v for k, v in counts.items()):
                        raise ValueError(f"Historical result mismatch for {profile} {version} {ds}")
                for mode, orders in TRIALS.items():
                    counts[mode + "_us"] = latency([
                        [ns for n in names for ns in samples[mode, version, i, n]]
                        for i in range(len(orders))])
                stats[version] = counts
            stats["changes_from"] = {
                v: changes(rows[v, ds], rows["new", ds]) for v in VERSIONS[:-1]}
            stats["changed_result_digests"] = sum(
                a != b for n in names for a, b in zip(digests["original", n], digests["new", n]))
            result[ds] = stats
        result["controls"] = {v: paired.controls(rows[v, "controls"], rows["new", "controls"])
                              for v in VERSIONS[:-1]}
        report["profiles"][profile] = result
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in (*VERSIONS, "work"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--score-only", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    os.environ.update(MIX_ENV="test", ERL_FLAGS="+S 6:6")
    work = args.work.resolve()
    work.mkdir(exist_ok=True, parents=True)
    trees = {k: getattr(args, k).resolve() for k in VERSIONS}
    revisions = {k: subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=t).decode().strip()
                 for k, t in trees.items()}
    if (revisions["release"] != "15c957f100e2fecc301a6ce831875f6531f82e24" or
            revisions["original"] != "29bc5cf9880c46cfc4a3e3a7bd1f3bcebcaf1376"):
        raise ValueError("Wrong baseline revision")
    for tree in trees.values():
        subprocess.run(["git", "diff", "--exit-code", "HEAD", "--", "lib"], cwd=tree, check=True)
    datasets = json.loads(mix(trees["release"], "export", os.environ["OBSCURA_RELEASE_GRETEL"]))
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    if not args.score_only:
        (work / "controls.json").write_text(json.dumps(controls(trees)))
        capture(trees, work)
        time_runs(trees, work, data)
    report = score(work, datasets)
    report.update(revisions=revisions, input_sha256=hashlib.sha256(data).hexdigest(),
                  ambiguity_controls=json.loads((work / "controls.json").read_bytes()))
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
