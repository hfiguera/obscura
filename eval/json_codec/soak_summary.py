"""Check experiment invariants and summarize the Efficient redaction soak."""

import json
import sys
from pathlib import Path
from statistics import median

root = Path(sys.argv[1])
runs = []
for workers in [1, 4]:
    for variant in ["before", "after"]:
        row = json.loads((root / f"{variant}-{workers}.json").read_text())
        assert (row["workers"], row["variant"]) == (workers, variant)
        assert row["warmup_s"] == 10 and row["duration_s"] == 300
        assert row["elapsed_us"] >= 300_000_000
        assert [s["seconds"] for s in row["samples"]] == list(range(0, 301, 10))
        assert row["trace"]["requests"] == 4 * workers * row["documents"]
        assert row["gcs"] == row["samples"][-1]["gcs"] - row["samples"][0]["gcs"]
        runs.append(row)

for key in [
    "revision",
    "native_sha256",
    "model_sha256",
    "input_sha256",
    "output_sha256",
    "documents",
    "borrowed_inputs",
    "batch_bytes",
    "elixir",
    "otp",
    "schedulers",
]:
    assert len({r[key] for r in runs}) == 1, key
for a, b in zip(runs[:2], runs[2:]):
    assert a["source_sha256"] == b["source_sha256"]
    assert a["borrowed_outputs"] == b["borrowed_outputs"]

retention = json.loads((root / "retention.json").read_text())
first = runs[0]
assert retention["revision"] == first["revision"]
assert retention["batch_bytes"] == first["batch_bytes"]
kept = retention["results"]
assert len({x["sha256"] for x in kept.values()}) == 1

lines = ["# Efficient redaction soak", ""]


def table(headers, rows):
    lines.append("| " + " | ".join(headers) + " |")
    lines.append("| " + " | ".join([":---"] + ["---:"] * (len(headers) - 1)) + " |")
    for values in rows:
        lines.append("| " + " | ".join(map(str, values)) + " |")
    lines.append("")


def phase(r):
    name = f"{r['workers']} · {r['variant']}"
    return f"[{name}]({r['variant']}-{r['workers']}.json)"


def rss(r, key):
    values = [s[key] / 1024 for s in r["samples"][1:]]
    stable = values[len(values) // 3 :]
    return (median(stable), max(values), stable[-1], stable[-1] - stable[0])


def gc(r):
    return r["gcs"] * 1000 / r["requests"]


def delta(a, b):
    return f"{(b / a - 1) * 100:+.2f}%"


total = sum(r["requests"] for r in runs)
lines += [
    f"""The four five-minute runs completed **{total:,} redactions** with zero errors or
worker restarts. All four full-corpus validation passes had identical result
hashes. Of {first["documents"]} redacted texts, {first["borrowed_outputs"]} shared the input buffer before the change
and {runs[1]["borrowed_outputs"]} did afterward. Each run link opens the raw JSON, including the 10-second samples.

The baseline uses `{first["revision"][:10]}`. The comparison uses working-tree
runtime modules. Elixir {first["elixir"]} ran on OTP {first["otp"]} with {first["schedulers"]} schedulers.
The native binary, model, input, and version-specific source hashes were checked
across runs. Each configuration ran once, so small differences may reflect run order
or normal variation.

## Changes from baseline
"""
]
table(
    ["Workers", "Requests/s", "p95", "GC per 1k", "BEAM RSS (MiB)", "Native sum (MiB)"],
    [
        [
            a["workers"],
            delta(a["rps"], b["rps"]),
            delta(a["p95_us"], b["p95_us"]),
            delta(gc(a), gc(b)),
            *(f"{rss(b, k)[0] - rss(a, k)[0]:+.2f}" for k in ["beam_kib", "native_kib"]),
        ]
        for a, b in zip(runs[::2], runs[1::2])
    ],
)

lines += [
    "RSS changes use the median from 110 through 300 seconds. Negative GC and latency changes indicate fewer collections and faster requests.",
    "",
    "## Throughput and latency",
    "",
]
table(
    ["Workers · version", "Requests", "Requests/s", "p50 µs", "p95 µs", "p99 µs"],
    [
        [phase(r), f"{r['requests']:,}", f"{r['rps']:,.1f}", r["p50_us"], r["p95_us"], r["p99_us"]]
        for r in runs
    ],
)
lines += [
    "Latency buckets round up to 10 µs. Throughput includes loop and histogram costs.",
    "",
    "## Resident memory in MiB",
    "",
]
for title, key in [("BEAM", "beam_kib"), ("Native sum", "native_kib")]:
    table(
        [title, "Steady median", "Sampled peak", "Final", "Growth 110–300 s"],
        [
            [phase(r), *(f"{v:.2f}" for v in rss(r, key)[:3]), f"{rss(r, key)[3]:+.2f}"]
            for r in runs
        ],
    )

lines += [
    """Samples use current RSS from `ps`. The BEAM includes the harness. Summing native
workers can count shared pages more than once. Peaks use the 30 samples after
time zero and can miss brief spikes. Following the project's convention, growth
uses the first sample after dropping the first third and the last sample.
The release workload's reference budgets are 64 MiB BEAM growth and 32 MiB per
worker for the native sum. This run uses a different corpus and omits fault injection.

## VM-wide garbage collection and memory
"""
]
table(
    [
        "Workers · version",
        "Collections",
        "GC per 1k",
        "Reclaimed words/req",
        "BEAM allocated MiB",
        "Binary MiB",
    ],
    [
        [
            phase(r),
            f"{r['gcs']:,}",
            f"{gc(r):,.1f}",
            f"{r['reclaimed_words'] / r['requests']:,.1f}",
            *(
                f"{median(s[k] for s in r['samples'][11:]) / 2**20:.3f}"
                for k in ["total_bytes", "binary_bytes"]
            ),
        ]
        for r in runs
    ],
)

lines += [
    """Collection counts and reclaimed words are VM-wide counter deltas over the
timed run. Allocator and binary columns show steady medians from `:erlang.memory/0`.
Reclaimed words measure the heap space recovered and exclude off-heap binary payloads.

### Separate trace after each soak
"""
]
table(
    ["Workers · version", "Role", "Requests", "Minor per 1k", "Major per 1k", "GC µs/req"],
    [
        [
            phase(r),
            role,
            f"{n:,}",
            f"{v['minor'] * 1000 / n:,.1f}",
            f"{v['major'] * 1000 / n:,.1f}",
            f"{v['ns'] / 1000 / n:.2f}",
        ]
        for r in runs
        for role in ["callers", "pool"]
        for n in [r["trace"]["requests"]]
        for v in [r["trace"][role]]
    ],
)

lines += [
    """Tracing uses four fresh corpus passes per caller. Durations sum GC event
intervals, which may overlap across callers. These short diagnostic runs use
new calling tasks and exclude the timing histogram. They cannot be added to
the five-minute VM counters or interpreted as service pause time.

## Output retention
"""
]
table(
    [
        "Runtime",
        "Shared outputs per corpus",
        "Shared retained outputs",
        "Output bytes",
        "Off-heap bytes held",
    ],
    [
        [
            v,
            r["borrowed_outputs"] if r else "—",
            kept[k]["borrowed"],
            f"{kept[k]['output_bytes']:,}",
            f"{kept[k]['off_heap_bytes']:,}",
        ]
        for v, r, k in [
            ("Before", runs[0], "before"),
            ("After", runs[1], "after"),
            ("After + caller copy", None, "copy"),
        ]
    ],
)

lines += [
    f"""The [retention check](retention.json) keeps one unchanged text from each of
256 distinct {first["batch_bytes"]:,}-byte batches. It varies the anonymizer and, for
the last row, adds Jason's `strings: :copy` on input. A fresh consumer receives
only the output texts. After GC it counts distinct off-heap binaries by ID.
This deliberately selected case measures retained backing storage. Its savings
depend on what the application keeps and do not translate directly to RSS.

## Method

The four configurations ran serially in fresh VMs in the order before 1, after 1,
after 4, before 4. Each native worker had one continuously active caller after
10 seconds of warm-up. Callers cycled through staggered offsets of the same
{first["documents"]} Generated Large held-out documents. Jason decoded a single compact
array with defaults before the clock started, leaving {first["borrowed_inputs"]} documents sharing
the source. `Obscura.redact/2` used the offline `:efficient` profile, with
`include_text: false` and `telemetry: false`. Each result was checked for
`:ran` and discarded. The comparisons isolate runtime ownership changes in
serving and redaction. They exclude batch decode cost and vault writes.

[Rerun instructions](../../json_codec/README.md#efficient-runtime-soak)
"""
]
(root / "report.md").write_text("\n".join(lines))
