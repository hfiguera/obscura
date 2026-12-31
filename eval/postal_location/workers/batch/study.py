"""Compare Efficient caller layouts on the frozen Generated Large split."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from bench_workers import GENERATED, ENTITIES, latency, mix

MODES = ['rows', 'copy', 'slices', 'texts', 'owned', 'heap', 'binary_limit', 'inline', 'collect', 'decode']
ROUNDS = {'time': len(MODES), 'trace': 3, 'verify': 1}


def measure(trees, work, data):
    for action, rounds in ROUNDS.items():
        for i in range(rounds):
            offset = (i * 3) % len(MODES)
            modes = MODES[offset:] + MODES[:offset]
            for version in list(trees)[::(-1 if i % 2 else 1)]:
                out = subprocess.check_output(
                    ["mix", "run", "--no-compile", str(HERE / "probe.exs"), action, *modes],
                    input=data, cwd=trees[version])
                (work / f"{action}-{i}-{version}.json").write_bytes(out)
                print(action, i, version, file=sys.stderr, flush=True)


def original(trees, work, data):
    # Keep the original worker, warmup, Fast pass, timers and iteration order.
    # Only the decoder in the parent changes for the intervention.
    runner = HERE.parents[1] / "redact.exs"
    source = runner.read_text().replace("__DIR__", json.dumps(str(runner.parent)))
    if source.count("Jason.decode!()") != 1:
        raise ValueError("Unexpected batch decoder")
    copied = work / "decode_copy.exs"
    copied.write_text(source.replace("Jason.decode!()", "Jason.decode!(strings: :copy)"))
    decoders = [("exact", runner), ("detached", copied)]
    for i in range(8):
        for label, script in decoders[::(-1 if i % 2 else 1)]:
            for version in list(trees)[::(-1 if (i // 2) % 2 else 1)]:
                out = subprocess.check_output(["mix", "run", "--no-compile", str(script)],
                                              input=data, cwd=trees[version])
                (work / f"{label}-{i}-{version}.json").write_bytes(out)
                print(label, i, version, file=sys.stderr, flush=True)


def trace_original(trees, work, data):
    runner = HERE.parents[1] / "redact.exs"
    source = runner.read_text().replace("__DIR__", json.dumps(str(runner.parent)))
    if source.count("Task.async(fn ->") != 1 or source.count("|> Task.await(:infinity)") != 1:
        raise ValueError("Unexpected worker")
    source = source.replace("Task.async(fn ->", "BatchWatch.run(true, fn -> Task.async(fn ->")
    source = source.replace("|> Task.await(:infinity)", "end)")
    script = work / "watch_batch.exs"
    for label in ("exact", "detached"):
        code = source if label == "exact" else source.replace("Jason.decode!()", "Jason.decode!(strings: :copy)")
        script.write_text(code)
        for i in range(3):
            for version in list(trees)[::(-1 if i % 2 else 1)]:
                out = subprocess.check_output(
                    ["mix", "run", "--no-compile", "-r", str(HERE / "watch.exs"), str(script)],
                    input=data, cwd=trees[version])
                (work / f"watch-{label}-{i}-{version}.json").write_bytes(out)


def profile(trees, work, data):
    for i in range(4):
        for version in list(trees)[::(-1 if i % 2 else 1)]:
            out = subprocess.check_output(["mix", "run", "--no-compile", str(HERE / 'profile.exs')],
                                          input=data, cwd=trees[version])
            (work / f"profile-{i}-{version}.json").write_bytes(out)


def trace_summary(events):
    major = [e for e in events if e[0] == "gc_major_start"]
    elapsed = 0
    for a, b in zip(events[::2], events[1::2], strict=True):
        if a[0].replace("_start", "_end") != b[0]:
            raise ValueError("Unpaired worker GC event")
        elapsed += b[-1] - a[-1]
    return dict(major=len(major), minor=len(events) // 2 - len(major),
                major_over_old_binary_limit=sum(e[2] > e[3] for e in major),
                initial_binary_words=events[0][1], gc_ms=round(elapsed / 1e6, 3))


def score(work, data, revisions):
    reference = json.loads((HERE.parent / "results.json").read_bytes())
    expected = reference['profiles']['efficient'][GENERATED]['output_sha256']['new']
    report = dict(revisions=revisions, input_sha256=hashlib.sha256(data).hexdigest(),
                  output_sha256=expected, entities=sorted(ENTITIES), builds={})
    for key, name in [('B', 'previous'), ('A', 'current')]:
        def load(label, i):
            run = json.loads((work / f"{label}-{i}-{key}.json").read_bytes())
            if set(run['entities']) != ENTITIES:
                raise ValueError("Wrong entity set")
            if 'stats' in run and report.setdefault('stats', run['stats']) != run['stats']:
                raise ValueError("Different input layout")
            return run['jobs']

        def timed(samples):
            if any(len(run) != 648 or min(run) <= 0 for run in samples):
                raise ValueError("Invalid timing sample")
            return latency(samples)

        result = {}
        for label in ('exact', 'detached'):
            trials = [load(label, i) for i in range(8)]
            result[label] = {p: timed([x[p][GENERATED] for x in trials])
                             for p in ('fast', 'efficient')}
            result[label]['efficient_gc'] = [
                trace_summary(load(f"watch-{label}", i)['efficient'][GENERATED]['events'])
                for i in range(3)]
        runs = {k: [load(k, i) for i in range(n)] for k, n in ROUNDS.items()}
        for mode in MODES:
            values = runs['verify'][0][mode]['values']
            if len(values) != 648 or hashlib.sha256(''.join(values).encode()).hexdigest() != expected:
                raise ValueError(f"Analysis or redaction changed in {name} {mode}")
            result[mode] = dict(
                call_us=timed([x[mode]['values'] for x in runs['time']]),
                prep_us=round(median(x[mode]['prep_ns'] for x in runs['time']) / 1000, 3),
                gc=[trace_summary(x[mode]['events']) for x in runs['trace']])
        result['profile'] = [json.loads((work / f"profile-{i}-{key}.json").read_bytes())
                             for i in range(4)]
        if any(row["calls"] != 648 for row in result["profile"]):
            raise ValueError("Incomplete serving trace")
        report['builds'][name] = result
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('previous', 'current', 'work'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--score-only', action='store_true')
    args = parser.parse_args()
    os.umask(0o077)
    os.environ.update(MIX_ENV='test', ERL_FLAGS='+S 6:6')
    trees = {'B': args.previous.resolve(), 'A': args.current.resolve()}
    revisions = {}
    for (key, path), rev in zip(trees.items(), ('bc98e56', 'e918914'), strict=True):
        head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=path).decode().strip()
        if not head.startswith(rev):
            raise ValueError("Unexpected revision")
        revisions['previous' if key == 'B' else 'current'] = head
        subprocess.run(['git', 'diff', '--exit-code', 'HEAD', '--', 'lib'], cwd=path, check=True)
    work = args.work.resolve()
    work.mkdir(exist_ok=True, parents=True)
    exported = json.loads(mix(trees['A'], 'export', os.environ['OBSCURA_RELEASE_GRETEL']))
    frozen = json.dumps(exported, ensure_ascii=False, sort_keys=True).encode()
    reference = json.loads((HERE.parent / "results.json").read_bytes())
    if hashlib.sha256(frozen).hexdigest() != reference["input_sha256"]:
        raise ValueError("Input changed")
    data = json.dumps({GENERATED: exported[GENERATED]}, ensure_ascii=False).encode()
    if not args.score_only:
        original(trees, work, data)
        measure(trees, work, data)
        trace_original(trees, work, data)
        profile(trees, work, data)
    print(json.dumps(score(work, data, revisions), sort_keys=True, indent=2))


if __name__ == '__main__':
    main()
