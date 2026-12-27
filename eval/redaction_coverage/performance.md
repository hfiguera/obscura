# End-to-end redaction performance

Compared main `0d32408` with the postal optimization based on `c913123`.
The [trial CSV](performance-results.csv) identifies the working tree by its
base commit in the revision column. There were 169,984 successful timed
calls. Each arrow below goes from main to the candidate.

The dense postal workloads passed the 15% throughput budget. The mixed
workloads passed the 5% budget for fast, efficient and balanced. **Accurate
failed at both caller levels** in the full comparison and passed in an
[isolated repeat](#accurate-repeat). The full performance check remains
red. The variance makes the size of the accurate overhead uncertain.

## Mixed inputs

| Profile | Callers | p50 ms | p95 ms | Calls/s | Change | Paired change range |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| fast | 1 | 0.110 → 0.117 | 0.492 → 0.479 | 5,554 → 5,483 | -1.3% | -2.5% to +0.0% |
| efficient | 1 | 0.403 → 0.414 | 1.864 → 1.877 | 1,563 → 1,534 | -1.8% | -2.6% to -1.1% |
| balanced | 1 | 20.93 → 21.20 | 22.40 → 22.79 | 47.39 → 46.77 | -1.3% | -2.2% to -0.4% |
| accurate | 1 | 49.34 → 54.62 | 57.77 → 70.08 | 24.69 → 20.94 | -15.2% | -25.8% to -0.3% |
| fast | 4 | 0.141 → 0.151 | 0.516 → 0.534 | 16,723 → 15,899 | -4.9% | -9.6% to -2.5% |
| efficient | 4 | 0.473 → 0.486 | 2.241 → 2.304 | 4,927 → 4,691 | -4.8% | -9.6% to -0.0% |
| balanced | 4 | 68.94 → 68.78 | 71.32 → 70.61 | 57.75 → 57.88 | +0.2% | -0.3% to +0.8% |
| accurate | 4 | 174.92 → 199.22 | 233.96 → 253.30 | 27.84 → 23.12 | -17.0% | -39.7% to +13.3% |

The percentage change is for calls per second. In the four-caller accurate
trials, main itself ranged from 15.1 to 33.2 calls/s. The paired changes
ranged from a 39.7% loss to a 13.3% gain. Caller reductions increased about
0.5%. These measurements include the time spent waiting for GPU inference
and do not identify a cause for the variation.

### Accurate repeat

After the live quality benchmarks finished, we ran four fresh pairs of
accurate trials with the same inputs and model settings, alternating which
build ran first. All 3,072 calls succeeded. The [separate trial data](performance-accurate-repeat.csv)
shows smaller throughput losses at both caller levels.

| Callers | p50 ms | p95 ms | Calls/s | Change | Paired change range | Mean peak RSS MiB |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 54.02 → 57.76 | 77.39 → 74.67 | 20.01 → 19.31 | -3.49% | -14.3% to +1.2% | 2,967.5 → 2,961.6 |
| 4 | 217.94 → 217.95 | 273.95 → 291.11 | 20.50 → 20.42 | -0.42% | -3.1% to +0.7% | 3,004.7 → 3,007.5 |

Main also slowed down between rounds. Both builds averaged about 20 calls/s
in this repeat. At four callers, p95 latency rose by 17 ms on the candidate.
Use a stable GPU runner to verify the mixed budget before release.

## Repeated postal records

One fast-profile caller redacted strings containing one or sixteen copies
of an address, SSN and email block. Default uses placeholders. Mask retains
the final four characters by default and deletes the SSN. The unit of
throughput is an entire string.

| Policy | Records | p50 ms | p95 ms | Calls/s | Change | Paired change range |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| default | 1 | 0.148 → 0.178 | 0.190 → 0.205 | 6,625 → 5,502 | -17.0% | -17.1% to -16.8% |
| mask | 1 | 0.149 → 0.178 | 0.169 → 0.205 | 6,624 → 5,499 | -17.0% | -17.2% to -16.7% |
| default | 16 | 1.444 → 1.567 | 1.633 → 1.793 | 683.33 → 630.44 | -7.7% | -8.1% to -7.4% |
| mask | 16 | 1.579 → 1.675 | 1.811 → 1.905 | 627.37 → 592.79 | -5.5% | -8.6% to -2.2% |

Before optimization, the same dense workloads on `c913123` lost 74.3% of
throughput with default replacements and 75.3% with masking versus their
paired main runs. Their median latencies were 5.812 and 6.277 ms respectively.
The 16-record cases now lose 7.7% and 5.5%. A single record still costs
about 30 microseconds more at the median. The 15% dense budget applies to
the 16-record tests. Single records are reported separately.

### Repeated scans

Each address used to classify subsequent lines independently. The
[postal parser](../../lib/obscura/recognizer/postal.ex) now shares line
facts, delimiter positions and relative street parses within one document.
It preserves each anchor's pending lines, depth budget and permissions.
Discarding repeated requests before entity and score filtering could
leave a remaining address without the ranges it needs. The anonymizer
instead sorts and deduplicates coordinates after filtering.

| Records | Previous line checks | Current line checks | Per-anchor requests | Distinct ranges |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 2 | 2 | 3 | 3 |
| 4 | 26 | 11 | 30 | 15 |
| 8 | 100 | 23 | 108 | 31 |
| 16 | 292 | 47 | 308 | 63 |
| 32 | 676 | 95 | 708 | 127 |

For 16 records the 63 distinct ranges form 48 disjoint intervals. The
[regression tests](../../test/obscura/recognizer/postal_index_test.exs)
also check each address independently. The structural check in `mix ci.base`
counts line classifications in a separate VM, outside all timed trials.
It checks both the amount of work and the required coverage.

## Coverage and operator checks

The [coverage and precision comparison](hybrid-comparison.md) still holds.
Across 2,648 documents, the live rerun matched every dataset result from
the pre-optimization branch, including exact-span precision. A paired
replay also matched all 35,732 individual coverage classifications.

| Profile | Fully covered | Partially covered | Exposed | Exact-span precision |
| --- | ---: | ---: | ---: | ---: |
| fast | 3,141 | 179 | 5,613 | 82.39% |
| efficient | 4,998 | 421 | 3,514 | 64.32% |
| balanced | 5,220 | 353 | 3,360 | 75.26% |
| accurate | 5,239 | 363 | 3,331 | 75.10% |

All 3,224 operator checks and 1,408 privacy holdout checks passed.
Differential fuzzing against main found no regressions in 24,576 fast
profile cases. All 11,008 callback isolation checks passed.

## Memory

All measurements below are means of observed peaks in MiB. RSS is the
BEAM process resident set sampled via `ps`. BEAM total comes from
`:erlang.memory/0`. Both are sampled every 50 ms and can miss brief peaks.
The last column shows the sum of native worker high-water marks for
efficient and the Emily allocator peak for GPU profiles. These figures can
overlap on unified memory and should be read separately. The native worker
peaks need not occur simultaneously.

| Profile | Callers | Process RSS | RSS difference | BEAM total | Native pool or GPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| fast | 1 | 137.5 → 138.1 | +0.6 | 77.4 → 78.2 | — |
| efficient | 1 | 128.6 → 133.4 | +4.8 | 71.8 → 72.7 | 89.1 → 88.1 |
| balanced | 1 | 1,592.5 → 1,599.1 | +6.7 | 96.8 → 101.8 | 1,487.0 → 1,487.0 |
| accurate | 1 | 2,972.1 → 2,968.9 | -3.2 | 109.9 → 111.5 | 2,838.6 → 2,838.6 |
| fast | 4 | 135.6 → 138.8 | +3.2 | 74.6 → 75.4 | — |
| efficient | 4 | 139.4 → 142.3 | +2.9 | 72.4 → 73.2 | 333.1 → 338.6 |
| balanced | 4 | 1,611.4 → 1,618.9 | +7.5 | 123.8 → 122.6 | 1,487.1 → 1,487.1 |
| accurate | 4 | 3,004.4 → 3,010.1 | +5.7 | 160.5 → 164.5 | 2,838.7 → 2,838.7 |

For the mixed workloads the largest increase in mean sampled peak RSS
was 7.5 MiB. GPU allocator peaks changed by less than 0.1 MiB. Native
worker peaks are shown separately. The dense default and mask tests added
0.8 and 1.9 MiB of sampled RSS respectively.

## Measurement protocol

The [runner](performance.exs) uses the public `Obscura.redact/2` API with a
prepared profile, default entity scope, `include_text: false` and telemetry
disabled. A failed request aborts the trial. Each row begins with 32 warm-up
calls. One or four fixed tasks process round-robin slices without think time.
Latency covers the API call. Throughput divides successful calls by wall time
including task startup and drain. It measures this closed workload, with no
external queue.

The three [frozen development selections](README.md#reproduce) supply 48
generated, 108 Synth V2 and 36 Nemotron documents. Within each dataset the
runner sorts by UTF-8 byte length and takes the midpoint of each equal-count
stratum. It mixes the 192 documents by SHA-256 of the text. All builds used
43,033 bytes per pass with the same ordered corpus digest
`de77de67dcf7ad50923f3ef68f1b6f7c0ea0305197b1125c444701abf1081b9b`.
Per trial and caller level, fast repeats the pass 40 times, efficient five
times and the GPU profiles once. Each postal trial uses 32 synthetic variants
and measures 4,096 one-record calls or 256 calls with 16 records each.

Runs were sequential on an Apple M4 Max with 128 GiB unified memory,
16 schedulers, Elixir 1.20.5 and OTP 29.2.1. The laptop was on AC power
when checked. Both builds used the same cached assets. Efficient used the
native Accelerate CPU pool with one worker per caller. Balanced and accurate
used Emily on GPU with fallback disabled and the backend checked at runtime.
The two builds produced different replacement counts by design. For example,
accurate emitted 405 items per mixed pass on the branch and 316 on main.

Each pair used fresh BEAM processes, alternating main first (`up`) and
branch first (`down`). Fast and accurate each have four pairs after additional
runs to check variability. Balanced, efficient and the postal workload each
have two pairs. Tables show arithmetic means of trial metrics, including
nearest-rank percentiles. Throughput change compares means. The range shows
the smallest and largest changes within individual pairs. This short
comparison excludes startup and provides no long-term memory or capacity
guarantee. Tail estimates from 192 calls are especially sensitive to noise.

The [trial data](performance-results.csv) contains timings in microseconds,
throughput in calls per second, memory in bytes, total replacement items
and reductions in the calling tasks. Reductions exclude native work and
other BEAM processes. The size column gives caller count for mixed workloads
and records per call for postal workloads. The steady memory columns are
the last samples in the measurement window.

## Reproduce

Use separate main and candidate checkouts with [the same offline assets](README.md#reproduce).
In each checkout export the environment below and compile before collecting
trials. The runner uses `--no-compile` to keep compilation outside measurement.

```sh
export MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily
export OBSCURA_EMILY_DEVICE=gpu OBSCURA_EMILY_FALLBACK=raise
mix compile --force --warnings-as-errors
```

From the candidate checkout, point `--main` at the built main checkout.
The [comparison script](compare_performance.py) uses Python 3 and the
standard library. Supply a new directory for each run.

```sh
mix run eval/redaction_coverage/performance.exs check
python3 eval/redaction_coverage/compare_performance.py eval/reports/perf \
  --main ../obscura-main --csv eval/reports/perf.csv
```

Omit `--main` to verify previously collected JSON files. The command
checks that inputs, runtime versions, model settings and request counts
agree, and that each build produces stable item counts. It writes the
requested CSV before exiting unsuccessfully if any mixed workload loses
5% or more throughput, or either dense workload loses 15% or more. Use
`--only accurate` for a separate diagnostic run. This timing check requires
model assets and a quiet machine. Regular CI runs the deterministic check.
