"""Run paired redaction trials or check a saved set of aggregate JSON reports."""

import argparse
import csv
import json
from pathlib import Path
from statistics import mean
import subprocess

RUNNER = Path(__file__).resolve().with_name("performance.exs")
ROOT = RUNNER.parents[2]
# Repeat the short CPU runs and the more variable dual-model runs.
PLAN = ("fast", "postal", "efficient", "balanced", "accurate", "fast2", "accurate2")


def trials(only):
    for trial in PLAN:
        profile = trial.rstrip("2")
        if only and profile != only:
            continue
        for order in ("up", "down"):
            pair = order + trial[len(profile):]
            builds = ("main", "candidate") if order == "up" else ("candidate", "main")
            levels = {"efficient": ("1", "4"), "postal": ("1",)}.get(profile, (order,))
            for build in builds:
                for level in levels:
                    yield profile, pair, build, level


def collect(directory, main, only):
    directory.mkdir(parents=True, exist_ok=False)
    for profile, pair, build, level in trials(only):
        dest = directory / f"{profile}-{pair}-{build}-{level}.json"
        opts = [] if profile == "postal" else [level]
        subprocess.run(
            ["mix", "run", "--no-compile", RUNNER, profile, *opts, dest],
            cwd=main if build == "main" else ROOT, check=True,
        )


def read_trials(directory, only):
    common, backends, revisions, counts, items = {}, {}, {}, {}, {}
    rows = []
    for profile, pair, build, level in trials(only):
        path = directory / f"{profile}-{pair}-{build}-{level}.json"
        report = json.loads(path.read_text())
        postal = profile == "postal"
        if report["profile"] != ("fast" if postal else profile):
            raise ValueError(f"Wrong profile in {path}")
        if revisions.setdefault(build, report["revision"]) != report["revision"]:
            raise ValueError(f"Revision changed during {build} trials")
        if not postal:
            for key in ("corpus", "documents", "input_bytes", "elixir", "otp", "schedulers"):
                if common.setdefault(key, report[key]) != report[key]:
                    raise ValueError(f"Mismatched {key} in {path}")
            pool = (profile, level if profile == "efficient" else None)
            if backends.setdefault(pool, report["backend"]) != report["backend"]:
                raise ValueError(f"Mismatched backend or model in {path}")
        if postal:
            expected = [(size, mode) for size in (1, 16) for mode in ("default", "mask")]
            actual = [(r["records_per_call"], r["mode"]) for r in report["rows"]]
        else:
            expected = {"up": [1, 4], "down": [4, 1], "1": [1], "4": [4]}[level]
            actual = [r["callers"] for r in report["rows"]]
        if actual != expected:
            raise ValueError(f"Missing or reordered measurements in {path}")
        for r in report["rows"]:
            scenario = "postal-" + r["mode"] if postal else profile
            size = r.get("records_per_call", r["callers"])
            key = (scenario, size)
            count = r["latency_us"]["count"]
            if postal and r["callers"] != 1:
                raise ValueError(f"Unexpected postal concurrency in {path}")
            if count <= 0 or counts.setdefault(key, count) != count:
                raise ValueError(f"Different request counts in {path}")
            if items.setdefault((build, key), r["items"]) != r["items"]:
                raise ValueError(f"Unstable replacement counts in {path}")
            if not r["samples"] or not r["rss_bytes"]["peak"] or not r["beam_bytes"]["peak"]:
                raise ValueError(f"Missing memory measurements in {path}")
            row = dict(scenario=scenario, size=size, pair=pair, build=build,
                       revision=report["revision"], callers=r["callers"], **r["latency_us"],
                       elapsed_us=r["elapsed_us"], throughput=count * 1e6 / r["elapsed_us"],
                       reductions_per_call=r["reductions_per_call"], items=r["items"],
                       samples=r["samples"])
            for resource in ("rss_bytes", "beam_bytes"):
                for stat in ("initial", "peak", "steady"):
                    row[resource + "_" + stat] = r[resource][stat]
            rows.append(dict(row, native_peak_bytes=r["native_peak_bytes"],
                             gpu_peak_bytes=r["gpu_peak_bytes"]))
    return rows


def check(rows):
    groups = {}
    for row in rows:
        key = row["scenario"], row["size"]
        group = groups.setdefault(key, {"main": [], "candidate": []})
        group[row["build"]].append(row["throughput"])
    failed = []
    for (scenario, size), group in groups.items():
        change = 100 * (mean(group["candidate"]) / mean(group["main"]) - 1)
        print(f"{scenario:15} {size:2}  {change:+.2f}%")
        if scenario.startswith("postal-"):
            if size == 1:  # Single records are reported separately from dense inputs.
                continue
            limit = 15
        else:
            limit = 5
        if change <= -limit:
            failed.append(f"{scenario} ({size})")
    if failed:
        raise SystemExit("Throughput budget exceeded for " + ", ".join(failed))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", type=Path)
    parser.add_argument("--main", type=Path, help="Collect fresh trials against this built checkout")
    parser.add_argument("--csv", type=Path)
    parser.add_argument("--only", choices=sorted({p.rstrip("2") for p in PLAN}),
                        help="Run or review a single workload for diagnosis")
    args = parser.parse_args()
    if args.main:
        collect(args.reports, args.main, args.only)
    results = read_trials(args.reports, args.only)
    if args.csv:
        with args.csv.open("w", newline="") as out:
            writer = csv.DictWriter(out, fieldnames=results[0], lineterminator="\n")
            writer.writeheader()
            writer.writerows(results)
    print(f"Checked {sum(r['count'] for r in results):,} calls")
    check(results)
