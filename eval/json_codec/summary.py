"""Validate matching inputs, configuration and outputs before comparing runs."""
import json
import sys
from pathlib import Path
from statistics import median


def compare(pairs):
    baseline, native = zip(*pairs)
    changes = [(b / a - 1) * 100 for a, b in pairs]
    return {
        "Jason": median(baseline),
        "JSON": median(native),
        "paired_change_pct": median(changes),
        "paired_range_pct": [min(changes), max(changes)],
        "pairs": pairs,
    }


def load_profile(folder):
    configs = []
    profile = {}
    for workers in [1, 4]:
        runs = []
        for pair in range(1, 9):
            group = []
            for codec in ["Jason", "JSON"]:
                path = folder / f"{pair}-{workers}-{codec}.json"
                report = json.loads(path.read_text())
                if report.pop("codec") != codec or report.pop("workers") != workers:
                    raise ValueError(f"Incorrect run identity in {path}")
                group.append(report.pop("results"))
                configs.append(report)
            runs.append(group)

        for action in ["analyze", "redact"]:
            metrics = {
                "requests_per_s": lambda r: r["requests_per_s"],
                "p50_us": lambda r: r["p50_us"],
                "p95_us": lambda r: r["p95_us"],
                "p99_us": lambda r: r["p99_us"],
                "mean_us": lambda r: r["mean_us"],
                "peak_beam_mib": lambda r: r["beam_bytes"]["peak"] / 2**20,
                "peak_beam_rss_mib": lambda r: r["beam_rss_bytes"]["peak"] / 2**20,
                "worker_peaks_mib": lambda r: r["sum_worker_lifetime_peak_rss_bytes"] / 2**20,
                "pool_after_gc_bytes": lambda r: r["pool_after_gc_bytes"],
            }
            values = {}
            for key in ["requests", "unique_inputs", "corpus_sha256", "output_sha256"]:
                unique = {r[action][key] for group in runs for r in group}
                if len(unique) != 1:
                    raise ValueError(f"Mismatch in {action} {workers} workers, {key}")
                values[key] = unique.pop()
            for key, fn in metrics.items():
                values[key] = compare([[fn(r[action]) for r in group] for group in runs])
            profile[f"{action}_{workers}"] = values
    if any(c != configs[0] for c in configs):
        raise ValueError("Inconsistent build or environment")
    return {"config": configs[0], "profile": profile}


def main(folder):
    results = load_profile(folder)
    replay = json.loads((folder / "replay.json").read_text())
    for case in replay["cases"].values():
        times = case.pop("us_per_operation")
        case["us_per_operation"] = compare([[r["Jason"], r["JSON"]] for r in times])
    results["replay"] = replay
    (folder / "summary.json").write_text(json.dumps(results, indent=2) + "\n")
    for name, row in results["profile"].items():
        print(name)
        for key, item in row.items():
            if isinstance(item, dict):
                print(f"  {key:22} {item['Jason']:9.2f} {item['JSON']:9.2f} "
                      f"{item['paired_change_pct']:+6.2f}% "
                      f"[{min(item['paired_range_pct']):+.2f}, {max(item['paired_range_pct']):+.2f}]")
    for name, case in replay["cases"].items():
        print(name, case["count"], case["heap_bytes_per_operation"])
        print({k: v for k, v in case["us_per_operation"].items() if k != "pairs"})


if __name__ == "__main__":
    main(Path(sys.argv[1]))
