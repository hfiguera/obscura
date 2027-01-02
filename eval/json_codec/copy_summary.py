"""Compare copy vs default within each codec and JSON vs Jason with both copying."""
import json
from pathlib import Path
from statistics import median
import sys

from summary import load_profile, compare


def relative(pairs):
    changes = [(b / a - 1) * 100 for a, b in pairs]
    return dict(median_pct=median(changes), range_pct=[min(changes), max(changes)],
                increases=sum(c > 0 for c in changes))


def profile_results(folder):
    modes = {m: load_profile(folder / m) for m in ["default", "copy"]}
    for mode, result in modes.items():
        if result["config"].pop("mode") != mode:
            raise ValueError("Unexpected decoder mode")
    if modes["default"]["config"] != modes["copy"]["config"]:
        raise ValueError("Inconsistent environments")
    report = dict(config=modes["copy"]["config"], profile={})
    for name, copy in modes["copy"]["profile"].items():
        base = modes["default"]["profile"][name]
        for key in ["corpus_sha256", "output_sha256", "requests", "unique_inputs"]:
            if copy[key] != base[key]:
                raise ValueError(f"{name} {key} mismatch")
        action, workers = name.split("_")
        for label, item in [("default", base), ("copy", copy)]:
            rounds = [
                [json.loads((folder / label / f"{i}-{workers}-{codec}.json").read_text())
                 ["results"][action] for codec in ("Jason", "JSON")]
                for i in range(1, 9)
            ]
            shared = {r["shared_texts"] for trial in rounds for r in trial}
            if len(shared) != 1 or (label == "copy" and shared != {0}):
                raise ValueError("Unexpected retained buffer")
            item["shared_texts"] = shared.pop()
            item["decode_us"] = compare([[r["decode_us"] for r in trial] for trial in rounds])
            item["with_decode_per_s"] = compare([
                [r["requests"] * 1e6 / (r["elapsed_us"] + r["decode_us"]) for r in trial]
                for trial in rounds])
        effect = {}
        for key, metric in copy.items():
            if isinstance(metric, dict):
                effect[key] = {codec: relative([(a[idx], b[idx]) for a, b in
                                                zip(base[key]["pairs"], metric["pairs"])])
                               for idx, codec in enumerate(["Jason", "JSON"])}
        report["profile"][name] = dict(default=base, copy=copy, effect=effect)
        print(name, "Jason default, copy | JSON default, copy | paired copy effects (%) | JSON vs Jason copy (%)")
        for key, metric in effect.items():
            print(f"{key:21}", *(f"{row[key][codec]:8.2f}" for codec in ["Jason", "JSON"]
                                   for row in [base, copy]),
                  *(f"{metric[c]['median_pct']:+5.2f}" for c in ["Jason", "JSON"]),
                  f"{copy[key]['paired_change_pct']:+6.2f}",
                  [round(x, 2) for x in copy[key]["paired_range_pct"]])
    return report


def main(folder):
    report = profile_results(folder)
    replay = json.loads((folder / "replay.json").read_text())
    for name, case in replay["cases"].items():
        times = case.pop("us_per_operation")
        metric = compare([[r["Jason"], r["JSON"]] for r in times])
        case["us_per_operation"] = metric
        print(name, metric["Jason"], metric["JSON"], metric["paired_change_pct"],
              case["heap_bytes_per_operation"])
    print("Retention", replay["retained_texts"])
    report["replay"] = replay
    batch = json.loads((folder / "batch.json").read_text())
    expected = report["profile"]["redact_1"]["copy"]["output_sha256"]
    if len(batch) != 12 or any(r["output_sha256"] != expected for trial in batch for r in trial.values()):
        raise ValueError("Incomplete batch or output mismatch")
    report["batch"] = {}
    for variant in batch[0]:
        results = {}
        for key in ["mean_us", "p95_us", "major", "minor", "gc_ms"]:
            samples = batch[:8] if key.endswith("_us") else batch[8:]
            results[key] = median(row[variant][key] for row in samples)
        report["batch"][variant] = results
        print(variant, results)
    (folder / "summary.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
