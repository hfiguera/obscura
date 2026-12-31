"""Benchmark first and subsequent calls in independent BEAM workers."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "gates"))
from compare_scans import (DATASETS, ENTITIES, ORDERS, PROFILES, VERSIONS, accuracy,
                           capture, changes, controls, latency, location, mix, paired)

TRIALS = {"redact": ORDERS, "analyze": ORDERS[:3], "verify": ORDERS[:1]}
MODES = ("cold", "warm")
GENERATED = "generated_large_template_heldout"


def time_runs(trees, work, datasets):
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    for action, orders in TRIALS.items():
        for i, order in enumerate(orders):
            for name in order:
                result = subprocess.check_output(
                    ["mix", "run", "--no-compile", str(HERE / "run.exs"), action, MODES[i % 2]],
                    input=data, cwd=trees[name])
                json.loads(result)
                (work / f"{action}-{i}-{name}.json").write_bytes(result)
                print(action, i + 1, name, file=sys.stderr, flush=True)


def batch_runs(trees, work, datasets):
    # Reproduce the earlier caller heap shape on the original problem case.
    data = json.dumps({GENERATED: datasets[GENERATED]}, ensure_ascii=False).encode()
    for i, order in enumerate(ORDERS):
        for name in order:
            out = subprocess.check_output(
                ["mix", "run", "--no-compile", str(HERE.parent / "redact.exs")],
                input=data, cwd=trees[name])
            (work / f"batch-{i}-{name}.json").write_bytes(out)
            print("batch", i + 1, name, file=sys.stderr, flush=True)


def trace_batch(trees, datasets):
    data = json.dumps(datasets[GENERATED], ensure_ascii=False).encode()
    result = {name: [] for name in trees}
    for order in ORDERS[:3]:
        for name in order:
            out = subprocess.check_output(
                ["mix", "run", "--no-compile", str(HERE / "gc.exs")], input=data, cwd=trees[name])
            trial = json.loads(out)
            if any(trial[p]["calls"] != len(datasets[GENERATED]) for p in PROFILES):
                raise ValueError("Incomplete GC trace")
            result[name].append(trial)
    return result


def allocations(trees, datasets):
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    return {v: json.loads(subprocess.check_output(
        ["mix", "run", "--no-compile", str(HERE / "allocations.exs")], cwd=tree, input=data))
        for v, tree in trees.items()}


def readers(trees):
    return {v: json.loads(subprocess.check_output(
        ["mix", "run", "--no-compile", str(HERE.parent / "readers.exs")], cwd=tree))
        for v, tree in trees.items()}


def samples(work, datasets):
    values = {}
    for action, orders in {**TRIALS, "batch": ORDERS}.items():
        for i, order in enumerate(orders):
            for version in order:
                trial = json.loads((work / f"{action}-{i}-{version}.json").read_bytes())
                if set(trial["entities"]) != ENTITIES:
                    raise ValueError("Unexpected entity set")
                for profile in PROFILES:
                    for ds in ([GENERATED] if action == "batch" else DATASETS):
                        job = trial["jobs"][profile][ds]
                        for mode in (["batch"] if action == "batch" else MODES):
                            series = job if mode == "batch" else job[mode]
                            if len(series) != len(datasets[ds]):
                                raise ValueError(f"Incomplete trial {action} {i} {profile} {ds}")
                            if action == "verify":
                                if any(len(x) != 64 for x in series):
                                    raise ValueError("Invalid output digest")
                            elif any(type(x) is not int or x <= 0 for x in series):
                                raise ValueError("Invalid duration")
                            values[action, i, version, profile, ds, mode] = series
    return values


def verify(values, profile, names):
    hashes = {}
    for version in VERSIONS:
        outputs = {}
        for mode in MODES:
            outputs[mode] = [h for ds in names
                             for h in values["verify", 0, version, profile, ds, mode]]
        if outputs["cold"] != outputs["warm"]:
            raise ValueError(f"Worker output mismatch {version} {profile} {names}")
        hashes[version] = hashlib.sha256("".join(outputs["cold"]).encode()).hexdigest()
    if hashes["original"] != hashes["new"]:
        raise ValueError(f"Changed analysis or redaction {profile} {names}")
    return hashes


def score(work, datasets):
    reference = json.loads((HERE.parent / "gates" / "results.json").read_bytes())
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    digest = hashlib.sha256(data).hexdigest()
    if digest != reference["input_sha256"]:
        raise ValueError("Changed benchmark text or annotations")
    values = samples(work, datasets)
    report = dict(inputs=reference["inputs"], input_sha256=digest, entities=sorted(ENTITIES),
                  orders={**TRIALS, "batch": ORDERS}, profiles={})
    for profile in PROFILES:
        rows = accuracy(work, datasets, profile, reference)
        result = {}
        for ds in (*DATASETS, "all"):
            names = DATASETS if ds == "all" else [ds]
            stats = {"output_sha256": verify(values, profile, names)}
            for version in VERSIONS:
                docs = rows[version, ds]
                counts = paired.counts(docs)
                supported = sum(t in ENTITIES for g, *_ in docs for t, _, _ in g)
                counts.update(supported_annotations=supported,
                              supported_f1=2 * counts["exact"] / (counts["predictions"] + supported),
                              supported_recall=counts["exact"] / supported, location=location(docs))
                baseline = "release" if version == "release" else "new"
                expected = reference["profiles"][profile][ds][baseline]
                if any(expected[k] != v for k, v in counts.items()):
                    raise ValueError(f"Accuracy mismatch {profile} {version} {ds}")
                for action in ("redact", "analyze"):
                    counts[action + "_us"] = {
                        mode: latency([[ns for n in names
                                        for ns in values[action, i, version, profile, n, mode]]
                                       for i in range(len(TRIALS[action]))])
                        for mode in MODES}
                if ds == GENERATED:
                    counts["batch_us"] = latency([
                        values["batch", i, version, profile, ds, "batch"] for i in range(len(ORDERS))])
                stats[version] = counts
            stats["changes_from"] = {
                v: changes(rows[v, ds], rows["new", ds]) for v in VERSIONS[:-1]}
            result[ds] = stats
        result["controls"] = {v: paired.controls(rows[v, "controls"], rows["new", "controls"])
                              for v in VERSIONS[:-1]}
        for ds in (*DATASETS, "controls"):
            if [r[:3] for r in rows["new", ds]] != [r[:3] for r in rows["original", ds]]:
                raise ValueError(f"Prediction or replacement change {profile} {ds}")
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
            revisions["original"] != "bc98e560c455aaa167bde0ff1834e238f95ab2e7"):
        raise ValueError("Wrong baseline revision")
    for tree in trees.values():
        subprocess.run(["git", "diff", "--exit-code", "HEAD", "--", "lib"], cwd=tree, check=True)
    datasets = json.loads(mix(trees["release"], "export", os.environ["OBSCURA_RELEASE_GRETEL"]))
    if not args.score_only:
        capture(trees, work)
        time_runs(trees, work, datasets)
        batch_runs(trees, work, datasets)
        (work / "gc.json").write_text(json.dumps(trace_batch(trees, datasets)))
        (work / "allocations.json").write_text(json.dumps(allocations(trees, datasets)))
        (work / "readers.json").write_text(json.dumps(readers(trees)))
        (work / "controls.json").write_text(json.dumps(controls(trees)))
    report = score(work, datasets)
    report.update(revisions=revisions,
                  generated_batch_gc=json.loads((work / "gc.json").read_bytes()),
                  efficient_readers=json.loads((work / "readers.json").read_bytes()),
                  fast_heap_words=json.loads((work / "allocations.json").read_bytes()),
                  ambiguity_controls=json.loads((work / "controls.json").read_bytes()))
    if report["efficient_readers"]["original"] != report["efficient_readers"]["new"]:
        raise ValueError("Changed Efficient reader trace")
    if report["ambiguity_controls"]["original"] != report["ambiguity_controls"]["new"]:
        raise ValueError("Ambiguity control mismatch")
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
