"""Check the paired runs and write a local comparison without source text."""
import json
import sys
from pathlib import Path


PROFILES = ("balanced", "accurate")
BACKENDS = ("emily", "emlx")
ACTIONS = ("analysis", "redaction")


def load(folder, profile, workers, backend):
    path = folder / f"{backend}-{profile}-{workers}.json"
    row = json.loads(path.read_text())
    if (row["profile"], row["workers"], row["backend"]) != (profile, workers, backend):
        raise ValueError(f"Wrong run identity in {path}")
    if profile == "openmed_pii":
        if row["mode"] != "sample" or row["cache_trim_threshold"] != 8 * 1024**3:
            raise ValueError(f"Unexpected OpenMed configuration in {path}")
        expected = [192, 192]
    else:
        expected = [2648, 192]
    if [row[a]["requests"] for a in ACTIONS] != expected:
        raise ValueError(f"Incomplete workload in {path}")
    return row


def check(rows, *fields):
    for field in fields:
        if any(row[field] != rows[0][field] for row in rows):
            raise ValueError(f"Mismatched {field} for {rows[0]['profile']}")


def accuracy(row):
    results = row["accuracy"]
    tp, fp, fn = [sum(m[k] for m in results.values()) for k in ("tp", "fp", "fn")]
    return {
        "precision": tp / (tp + fp),
        "recall": tp / (tp + fn),
        "f1": 2 * tp / (2 * tp + fp + fn),
        "per_dataset_f1": {name: m["f1"] for name, m in results.items()},
    }


def score_drift(folder, profile, rows):
    # Spans were already checked for equality, including multiplicity.
    scores = []
    for backend in BACKENDS:
        path = folder / f"{backend}-{profile}-4.json.scores"
        scores.append(json.loads(path.read_text()))
    expected = sum(m["tp"] + m["fp"] for m in rows[0]["accuracy"].values())
    if any(len(values) != expected for values in scores):
        raise ValueError("Unexpected prediction count")
    diffs = [abs(x - y) for x, y in zip(*scores)]
    return {
        "predictions": len(diffs),
        "changed": sum(d != 0 for d in diffs),
        "max_abs": max(diffs),
        "mean_abs": sum(diffs) / len(diffs),
    }


def compare_openmed(folder, rows):
    check(rows, "models")
    result = {"accuracy": {}, "changed_documents": {}}
    pairs = []
    for backend in BACKENDS:
        runs = [r for r in rows if r["backend"] == backend]
        check(runs, "spans_sha256", "accuracy", "redaction_sha256", "scores_sha256")
        result["accuracy"][backend] = accuracy(runs[0])
        paths = [folder / f"{backend}-openmed_pii-{w}.json.pairs" for w in (1, 4)]
        first, second = [json.loads(p.read_text()) for p in paths]
        if first != second:
            raise ValueError(f"Inconsistent predictions across {backend} worker counts")
        pairs.append(first)

    for key in ("spans", "redactions"):
        a, b = [p[key] for p in pairs]
        if len(a) != 192 or len(b) != 192:
            raise ValueError(f"Incomplete paired {key} fingerprints")
        result["changed_documents"][key] = sum(x != y for x, y in zip(a, b))
    if result["changed_documents"]["spans"] == 0:
        check(rows, "spans_sha256", "accuracy")
    print("openmed_pii", result)
    return {**result, "runs": rows}


def main(folder, profiles=PROFILES):
    runs = [
        load(folder, profile, workers, backend)
        for profile in profiles for workers in (1, 4) for backend in BACKENDS
    ]
    check(runs, "selections", "schedulers", "elixir", "otp")
    for backend in BACKENDS:
        check([r for r in runs if r["backend"] == backend], "versions")
    for dep in ("nx", "bumblebee", "axon"):
        if len({r["versions"][dep] for r in runs}) != 1:
            raise ValueError(f"Mismatched {dep} version")

    summary = {}
    for profile in profiles:
        rows = [r for r in runs if r["profile"] == profile]
        if profile == "openmed_pii":
            summary[profile] = compare_openmed(folder, rows)
        else:
            check(rows, "models", "spans_sha256", "accuracy", "redaction_sha256")
            for backend in BACKENDS:
                check([r for r in rows if r["backend"] == backend], "scores_sha256")
            summary[profile] = {
                "accuracy": accuracy(rows[0]),
                "score_drift": score_drift(folder, profile, rows),
                "runs": rows,
            }
            print(profile, summary[profile]["accuracy"], summary[profile]["score_drift"])
        for action in ACTIONS:
            print(action, "callers backend req/s delta p50_ms p95_ms p99_ms RSS_MiB MLX_MiB BEAM_MiB GC/req")
            for row in rows:
                m = row[action]
                if row["backend"] == "emily":
                    baseline = m["rps"]
                print(row["workers"], row["backend"], f'{m["rps"]:.2f}',
                      f'{m["rps"] / baseline - 1:+.1%}',
                      *(round(m["latency_us"][k] / 1000, 2) for k in ("p50", "p95", "p99")),
                      *(round(m[k]["peak"] / 2**20) for k in ("rss", "mlx", "beam")),
                      round(m["collections_per_request"], 2))
    (folder / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")


if __name__ == "__main__":
    if len(sys.argv) == 2:
        main(Path(sys.argv[1]))
    elif sys.argv[2:] == ["openmed_pii"]:
        main(Path(sys.argv[1]), ("openmed_pii",))
    else:
        raise SystemExit("usage: summary.py DIRECTORY [openmed_pii]")
