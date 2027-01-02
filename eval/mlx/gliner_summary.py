"""Check six Urchade runs and compare output fingerprints without source text."""

import json
import sys
from pathlib import Path

from summary import ACTIONS, accuracy, check, load


PROFILE = "hybrid_gliner_urchade"
BACKENDS = ("ortex", "emily", "emlx")


def fingerprints(folder, row):
    path = folder / f"{row['backend']}-{PROFILE}-{row['workers']}.json.pairs"
    data = json.loads(path.read_text())
    if len(data["spans"]) != 2648 or len(data["redactions"]) != 192:
        raise ValueError(f"Incomplete paired outputs in {path}")
    return data


def compare(folder):
    runs = [
        load(folder, PROFILE, workers, backend)
        for workers in (1, 4) for backend in BACKENDS
    ]
    check(runs, "selections", "schedulers", "elixir", "otp", "mode")
    models = [r["models"]["gliner"] for r in runs]
    check(models, "model", "revision", "config_hash")
    check([r["models"] for r in runs if r["backend"] != "ortex"], "gliner")
    if len({r["versions"]["nx"] for r in runs}) != 1:
        raise ValueError("Mismatched Nx versions")

    results = {"runs": runs, "accuracy": {}, "changed_documents": {}}
    pairs = {}
    for backend in BACKENDS:
        rows = [r for r in runs if r["backend"] == backend]
        check(rows, "models", "versions", "spans_sha256", "redaction_sha256", "accuracy")
        for row in rows:
            expected = None if backend == "ortex" else 8 * 1024**3
            if row["cache_trim_threshold"] != expected:
                raise ValueError(f"Unexpected cache policy for {backend}")
            if any((row[a]["mlx"] is None) != (backend == "ortex") for a in ACTIONS):
                raise ValueError(f"Unexpected allocator data for {backend}")
        first, second = [fingerprints(folder, r) for r in rows]
        if first != second:
            raise ValueError(f"Different decisions across {backend} worker counts")
        pairs[backend] = first
        results["accuracy"][backend] = accuracy(rows[0])

    for a, b in [("emily", "emlx"), ("ortex", "emlx"), ("ortex", "emily")]:
        results["changed_documents"][f"{a}_vs_{b}"] = {
            key: sum(x != y for x, y in zip(pairs[a][key], pairs[b][key]))
            for key in ("spans", "redactions")
        }

    return results


def cache_runs(folder, runs):
    samples = []
    for full in runs:
        b, w = full["backend"], full["workers"]
        if b == "ortex":
            continue
        pair = []
        for limit in (8, 48):
            path = folder / f"{b}-{w}-{limit}.json"
            row = json.loads(path.read_text())
            check([full, row], "profile", "backend", "workers", "models", "selections",
                  "versions", "elixir", "otp", "schedulers", "redaction_sha256")
            if row["mode"] != "sample" or row["cache_trim_threshold"] != limit * 1024**3:
                raise ValueError(f"Unexpected cache configuration in {path}")
            if any(row[a]["requests"] != 192 for a in ACTIONS):
                raise ValueError(f"Incomplete sample in {path}")
            pair.append(row)
        check(pair, "spans_sha256", "accuracy")
        samples.extend(pair)
    return samples


def main(folder, cache=None):
    results = compare(folder)
    if cache:
        results["cache_runs"] = cache_runs(cache, results["runs"])
        print("workers backend cleanup_GiB analyze/s redact/s end_cache_GiB")
        for row in results["cache_runs"]:
            print(row["workers"], row["backend"], row["cache_trim_threshold"] // 2**30,
                  *(round(row[a]["rps"], 2) for a in ACTIONS),
                  round(row["redaction"]["mlx"]["cache"] / 2**30, 2))
    for key in ("accuracy", "changed_documents"):
        print(key, results[key])
    for action in ACTIONS:
        print(action, "workers backend req/s p50_ms p95_ms RSS_MiB MLX_MiB BEAM_MiB GC/req")
        for row in results["runs"]:
            m = row[action]
            print(row["workers"], row["backend"], round(m["rps"], 2),
                  *(round(m["latency_us"][k] / 1000, 2) for k in ("p50", "p95")),
                  *(round(m[k]["peak"] / 2**20) if m[k] else "-" for k in ("rss", "mlx", "beam")),
                  round(m["collections_per_request"], 2))
    (folder / "summary.json").write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]) if len(sys.argv) == 3 else None)
