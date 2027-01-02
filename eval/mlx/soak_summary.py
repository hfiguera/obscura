"""Validate paired MLX soaks and summarize sustained redaction performance."""

import json
import sys
from pathlib import Path
from statistics import median

from summary import BACKENDS, PROFILES, check

MIB = 1024**2


def load(folder, backend, profile, workers, seconds):
    path = folder / f"{backend}-{profile}-{workers}.json"
    run = json.loads(path.read_text())
    queue_count = 2 if backend == "emlx" and workers == 4 else "default"
    expected = {
        "backend": backend,
        "profile": profile,
        "workers": workers,
        "queues": queue_count,
        "cache_limit": 128 * MIB if backend == "emlx" else None,
        "documents": 192,
        "duration_s": seconds,
    }
    for key, value in expected.items():
        if run[key] != value:
            raise ValueError(f"Incorrect {key} in {path}")
    samples = run["samples"]
    if (len(samples) != seconds + 1 or run["elapsed_us"] < seconds * 1_000_000
            or samples[0]["requests"] != 0 or samples[-1]["requests"] > run["requests"]
            or len(run["by_worker"]) != workers or min(run["by_worker"]) <= 0
            or sum(run["by_worker"]) != run["requests"] or run["requests"] != run["latency_us"]["count"]
            or run["mlx"]["peak"] <= 0):
        raise ValueError(f"Incomplete soak in {path}")
    for left, right in zip(samples, samples[1:]):
        if right["at_us"] <= left["at_us"] or right["requests"] < left["requests"]:
            raise ValueError(f"Out-of-order samples in {path}")
    return run


def metrics(run):
    samples = run["samples"]
    # The final sample can race worker teardown. Use populated windows for trends.
    busy = samples[1:-1] or samples[:1]
    window = max(1, min(30, len(busy) // 2))
    early, late = busy[:window], busy[-window:]
    rates = []
    for i in range(60, len(samples), 60):
        first, last = samples[i - 60], samples[i]
        rates.append((last["requests"] - first["requests"]) * 1e6 / (last["at_us"] - first["at_us"]))

    results = {
        "requests": run["requests"],
        "rps": run["rps"],
        "minute_rps": rates,
        "collections_per_request": run["collections_per_request"],
        "words_per_request": run["words_per_request"],
        "mlx_peak_mib": run["mlx"]["peak"] / MIB,
        "window_samples": window,
    }
    for pct in ("p50", "p95", "p99"):
        results[pct + "_ms"] = run["latency_us"][pct] / 1000
    for key in ("rss", "beam", "binary", "active", "cache"):
        def read(sample):
            values = sample["mlx"] if key in ("active", "cache") else sample
            return values[key] / MIB

        results[key + "_peak_sample_mib"] = max(map(read, samples))
        results[key + "_early_mib"] = median(map(read, early))
        results[key + "_late_mib"] = median(map(read, late))
        results[key + "_change_mib"] = results[key + "_late_mib"] - results[key + "_early_mib"]
    return results


def summarize(folder, seconds):
    runs = [
        load(folder, backend, profile, workers, seconds)
        for profile in PROFILES for workers in (1, 4) for backend in BACKENDS
    ]
    check(runs, "input_sha256", "selections", "warmup_s", "schedulers", "otp", "elixir")
    for dep in ("nx", "bumblebee", "axon"):
        if len({r["versions"][dep] for r in runs}) != 1:
            raise ValueError(f"Mismatched {dep} version")
    for backend in BACKENDS:
        check([r for r in runs if r["backend"] == backend], "versions")
    for profile in PROFILES:
        check([r for r in runs if r["profile"] == profile],
              "models", "output_sha256", "redaction_sha256")
    pairs = []
    for emily, emlx in zip(runs[::2], runs[1::2]):
        a, b = metrics(emily), metrics(emlx)
        changes = {
            k: 100 * (b[k] / a[k] - 1)
            for k in ("rps", "p95_ms", "mlx_peak_mib", "rss_peak_sample_mib",
                      "collections_per_request", "words_per_request") if a[k]
        }
        pairs.append(dict(profile=emily["profile"], workers=emily["workers"],
                          emily=a, emlx=b, change_pct=changes))
    return runs, pairs


def report(runs, pairs):
    first = runs[0]
    versions = {k: v for r in runs for k, v in r["versions"].items()}
    lines = [
        "# Emily and EMLX sustained redaction",
        "",
        f"Each of the eight runs used a fresh VM and a {first['duration_s']}-second measurement "
        f"window after {first['warmup_s']} seconds of warm-up. "
        f"All {sum(r['requests'] for r in runs):,} timed calls matched their reference "
        "redacted text, replacement operators, entities and source and replacement byte offsets. "
        "Reference fingerprints matched across backends and caller counts within each profile. "
        "This checks agreement on 192 documents. It does not measure accuracy against labels.",
        "",
        f"Elixir {first['elixir']}, OTP {first['otp']}, {first['schedulers']} schedulers, "
        f"Nx {versions['nx']}, Axon {versions['axon']}, Bumblebee {versions['bumblebee']}, "
        f"Emily {versions['emily']} and EMLX {versions['emlx']}. "
        "Each profile shared one prepared runtime. EMLX used its default GPU queue with one "
        "caller and two round-robin queues with four. Only the EMLX benchmark VMs set a "
        "128 MiB allocator cache target. Emily used its default queue and allocator.",
        "",
        "## End-to-end performance",
        "",
        "Changes are relative to Emily. Latencies cover the API alone. Throughput includes "
        "fingerprinting and the final in-flight calls. GC figures apply to the whole VM.",
        "",
        "| Profile | Callers | Backend | Calls | Calls/s | Change | p50 ms | p95 ms | p99 ms | GC/call | Reclaimed words/call |",
        "|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for pair in pairs:
        for backend in BACKENDS:
            m = pair[backend]
            change = "-" if backend == "emily" else f"{pair['change_pct']['rps']:+.1f}%"
            lines.append(
                f"| {pair['profile']} | {pair['workers']} | {backend} | {m['requests']:,} | "
                f"{m['rps']:.2f} | {change} | {m['p50_ms']:.1f} | {m['p95_ms']:.1f} | "
                f"{m['p99_ms']:.1f} | {m['collections_per_request']:.2f} | {m['words_per_request']:,.0f} |"
            )
    lines.extend([
        "", "## Memory in MiB", "",
        "RSS and BEAM peaks are sampled once per second. MLX peak is the allocator's active "
        "high-water mark since warm-up. These measurements overlap on Apple Silicon. "
        f"Early and late values are medians of the first and last {pairs[0]['emily']['window_samples']} "
        "in-flight samples, excluding shutdown. Cache is reusable allocator memory. "
        "A cache target does not cap active memory or total RSS.",
        "",
        "| Profile | Callers | Backend | Peak RSS | Early RSS | Late RSS | RSS change | Peak BEAM | Peak MLX | Late active MLX | Late cache |",
        "|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ])
    for pair in pairs:
        for backend in BACKENDS:
            m = pair[backend]
            lines.append(
                f"| {pair['profile']} | {pair['workers']} | {backend} | {m['rss_peak_sample_mib']:.0f} | "
                f"{m['rss_early_mib']:.0f} | {m['rss_late_mib']:.0f} | {m['rss_change_mib']:+.1f} | "
                f"{m['beam_peak_sample_mib']:.0f} | {m['mlx_peak_mib']:.0f} | "
                f"{m['active_late_mib']:.0f} | {m['cache_late_mib']:.0f} |"
            )
    lines.extend(["", "## Calls per second by minute", "", "Runs are listed in execution order.", ""])
    for run in sorted(runs, key=lambda r: r["started"]):
        prefix = f"{run['backend']}-{run['profile']}-{run['workers']}"
        rates = " / ".join(f"{rate:.2f}" for rate in metrics(run)["minute_rps"])
        lines.append(f"- [{prefix}]({prefix}.json)  {rates}")
    lines.extend(["", "One run per configuration on a shared host. The order reverses between pairs. "
                  "Host variability and short spikes between samples remain sources of uncertainty. "
                  "See the [reproduction guide](../../mlx/README.md) and [numeric summary](summary.json).", ""])
    return "\n".join(lines)


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    runs, pairs = summarize(folder, int(sys.argv[2]))
    (folder / "summary.json").write_text(json.dumps(pairs, indent=2) + "\n")
    markdown = report(runs, pairs)
    (folder / "results.md").write_text(markdown)
    print(markdown)
