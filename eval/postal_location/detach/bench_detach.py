"""Compare selective detachment with the previous branch and 0.5.1."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / 'workers'))
from bench_workers import (DATASETS, ENTITIES, MODES, ORDERS, PROFILES, VERSIONS,
                           accuracy, capture, changes, controls, latency, location,
                           mix, paired, readers, verify)


def run(tree, script, args, data, detached):
    command = ["mix", "run", "--no-compile", str(HERE.parent / script), *args]
    if detached:
        command.append("--detach")
    return json.loads(subprocess.check_output(command, input=data, cwd=tree))


def batches(trees, datasets, work, check=False):
    action = "batch_check" if check else "batch"
    for i, order in enumerate(ORDERS[:1] if check else ORDERS):
        for version in order:
            result = {}
            for ds in DATASETS:
                # Each export has its own backing binary, as in the original GC study.
                data = json.dumps({ds: datasets[ds]}, ensure_ascii=False).encode()
                result[ds] = run(trees[version], "redact.exs", ["verify"] if check else [],
                                 data, version == "new")
            (work / f"{action}-{i}-{version}.json").write_text(json.dumps(result))
            print(action, i + 1, version, file=sys.stderr, flush=True)


# The first call in a new worker and steady state are separate in every round.
TRIALS = {"redact": ORDERS, "many": ORDERS[:3], "verify": ORDERS[:1], "verify_many": ORDERS[:1]}


def workers(trees, datasets, work):
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    for action, orders in TRIALS.items():
        for i, order in enumerate(orders):
            for version in order:
                result = run(trees[version], "workers/run.exs", [action, MODES[i % 2]],
                             data, version == "new" and action in ("redact", "verify"))
                (work / f"{action}-{i}-{version}.json").write_text(json.dumps(result))
                print(action, i + 1, version, file=sys.stderr, flush=True)


def audit(tree, datasets, work):
    data = b'\n'.join(json.dumps({ds: datasets[ds]}, ensure_ascii=False).encode() for ds in DATASETS)
    out = subprocess.check_output(["mix", "run", "--no-compile", str(HERE / "audit.exs")],
                                  cwd=tree, input=data)
    (work / "audit.json").write_bytes(out)


def samples(work, datasets):
    values, preparation = {}, {}
    for action, orders in {**TRIALS, 'batch': ORDERS, 'batch_check': ORDERS[:1]}.items():
        is_batch = action.startswith('batch')
        check = action in ('verify', 'verify_many', 'batch_check')
        for i, order in enumerate(orders):
            for version in order:
                result = json.loads((work / f"{action}-{i}-{version}.json").read_bytes())
                for ds in DATASETS:
                    trial = result[ds] if is_batch else result
                    if set(trial['entities']) != ENTITIES:
                        raise ValueError('Unexpected entity set')
                    prep = trial['prep_ns'].get(ds, 0)
                    if (prep > 0) != (version == 'new' and 'many' not in action):
                        raise ValueError('Unexpected detachment mode')
                    preparation[action, i, version, ds] = prep
                    size = len(datasets[ds])
                    for p in PROFILES:
                        job = trial['jobs'][p][ds]
                        for mode in (['batch'] if is_batch else MODES):
                            series = job if is_batch else job[mode]
                            if action == 'verify_many':
                                series = [h for group in series for h in group]
                            expected = (size + 31) // 32 if action == 'many' else size
                            if len(series) != expected:
                                raise ValueError(f"Incomplete {action} {i} {p} {ds}")
                            if check:
                                if any(len(x) != 64 for x in series):
                                    raise ValueError('Invalid digest')
                            elif any(type(x) is not int or x <= 0 for x in series):
                                raise ValueError('Invalid timing')
                            values[action, i, version, p, ds, mode] = series
    return values, preparation


def check_outputs(values, profile, names, reference):
    hashes = verify(values, profile, names)
    many = {}
    for v in VERSIONS:
        key = 'release' if v == 'release' else 'new'
        if hashes[v] != reference['output_sha256'][key]:
            raise ValueError(f"Changed single-request outputs {v} {profile} {names}")
        for ds in names:
            if (values['batch_check', 0, v, profile, ds, 'batch'] !=
                    values['verify', 0, v, profile, ds, 'cold']):
                raise ValueError(f"Changed retained-batch outputs {v} {profile} {ds}")
        cold, warm = [[h for ds in names for h in values['verify_many', 0, v, profile, ds, m]]
                      for m in MODES]
        if cold != warm:
            raise ValueError(f"Unstable native batch {v} {profile} {names}")
        many[v] = hashlib.sha256(''.join(cold).encode()).hexdigest()
    if many['original'] != many['new']:
        raise ValueError(f"Changed native analysis or anonymization {profile} {names}")
    return dict(output_sha256=hashes, many_sha256=many)


def timings(values, preparation, profile, names, count, v):
    def runs(action, mode, n):
        return [[ns for ds in names for ns in values[action, i, v, profile, ds, mode]]
                for i in range(n)]

    batch = runs('batch', 'batch', len(ORDERS))
    costs = [sum(preparation['batch', i, v, ds] for ds in names) for i in range(len(ORDERS))]
    retained = latency(batch)
    retained.update(prep_us=round(median(costs) / 1000, 3),
                    with_prep_us=round(median(sum(x) + c for x, c in zip(batch, costs))
                                       / (1000 * count), 3))
    redaction, native = {}, {}
    for mode in MODES:
        redaction[mode] = latency(runs('redact', mode, len(TRIALS['redact'])))
        calls = runs('many', mode, len(TRIALS['many']))
        native[mode] = dict(per_call=latency(calls), calls=len(calls[0]),
                            per_document=round(median(map(sum, calls)) / (1000 * count), 3))
    return dict(batch_us=retained, redact_us=redaction, analyze_many_us=native)


def score(work, datasets):
    reference = json.loads((HERE.parent / 'workers' / 'results.json').read_bytes())
    data = json.dumps(datasets, ensure_ascii=False, sort_keys=True).encode()
    digest = hashlib.sha256(data).hexdigest()
    if digest != reference['input_sha256']:
        raise ValueError("Frozen corpus changed")
    values, prep = samples(work, datasets)
    report = dict(inputs=reference['inputs'], input_sha256=digest, entities=sorted(ENTITIES),
                  orders={**TRIALS, 'batch': ORDERS, 'batch_check': ORDERS[:1]}, profiles={})
    for p in PROFILES:
        rows = accuracy(work, datasets, p, reference)
        profile = {}
        for ds in (*DATASETS, 'all'):
            names = DATASETS if ds == 'all' else [ds]
            ref = reference['profiles'][p][ds]
            stats = check_outputs(values, p, names, ref)
            for v in VERSIONS:
                docs = rows[v, ds]
                counts = paired.counts(docs)
                supported = sum(t in ENTITIES for g, *_ in docs for t, _, _ in g)
                counts.update(supported_annotations=supported,
                              supported_f1=2 * counts['exact'] / (counts['predictions'] + supported),
                              supported_recall=counts['exact'] / supported, location=location(docs))
                expected = ref['release' if v == 'release' else 'new']
                if any(expected[k] != val for k, val in counts.items()):
                    raise ValueError(f"Accuracy mismatch {p} {v} {ds}")
                counts.update(timings(values, prep, p, names, len(docs), v))
                stats[v] = counts
            stats['changes_from'] = {v: changes(rows[v, ds], rows['new', ds]) for v in VERSIONS[:-1]}
            profile[ds] = stats
        profile['controls'] = {v: paired.controls(rows[v, 'controls'], rows['new', 'controls'])
                               for v in VERSIONS[:-1]}
        for ds in (*DATASETS, 'controls'):
            if [r[:3] for r in rows['new', ds]] != [r[:3] for r in rows['original', ds]]:
                raise ValueError(f"Prediction or replacement change {p} {ds}")
        report['profiles'][p] = profile
    report['detachment'] = json.loads((work / 'audit.json').read_bytes())
    for ds in DATASETS:
        if report['detachment'][ds]['documents'] != len(datasets[ds]):
            raise ValueError(f"Incomplete audit {ds}")
    for label in ('controls', 'readers'):
        checks = json.loads((work / f"{label}.json").read_bytes())
        if checks['original'] != checks['new']:
            raise ValueError(f"Changed {label}")
        report[label] = checks
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in (*VERSIONS, 'work'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--score-only', action='store_true')
    args = parser.parse_args()
    os.umask(0o077)
    os.environ.update(MIX_ENV='test', ERL_FLAGS='+S 6:6')
    work = args.work.resolve()
    work.mkdir(exist_ok=True, parents=True)
    trees = {k: getattr(args, k).resolve() for k in VERSIONS}
    revisions = {k: subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=t).decode().strip()
                 for k, t in trees.items()}
    if (revisions['release'] != '15c957f100e2fecc301a6ce831875f6531f82e24' or
            revisions['original'] != 'e0e0d264df244882b25e218cad648be8d034f18a'):
        raise ValueError('Wrong baseline revision')
    for tree in trees.values():
        subprocess.run(['git', 'diff', '--exit-code', 'HEAD', '--', 'lib'], cwd=tree, check=True)
    datasets = json.loads(mix(trees['release'], 'export', os.environ['OBSCURA_RELEASE_GRETEL']))
    if not args.score_only:
        batches(trees, datasets, work)
        workers(trees, datasets, work)
        batches(trees, datasets, work, check=True)
        audit(trees['new'], datasets, work)
        capture(trees, work)
        (work / 'controls.json').write_text(json.dumps(controls(trees)))
        (work / 'readers.json').write_text(json.dumps(readers(trees)))
    print(json.dumps(dict(score(work, datasets), revisions=revisions), indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
