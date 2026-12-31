# Shared deterministic phone scanning

This experiment compares commit `7db7b913cc4d59353ccebb4433ed321beddeed8c`
with the new implementation. The default phone recognizer in Fast and
Efficient now scans for the 17 standard patterns and the two extended
patterns together. The hybrid scanner includes a separate capture for
regional candidates. Both preserve the original rule priority and allow
different rules to match overlapping spans. Caller-supplied parsers and
validators keep their existing scans.

## Results

Across the four datasets, the mean time for deterministic phone detection
fell 53.6%. A separate count of `Regex.scan/3` calls in the phone recognizer
fell from 104,975 to 5,525, one scan for each document that passed the
numeric prefilter. The regional metadata table stayed unloaded.

The mean for the full deterministic Fast profile fell 8.7%, and its
p95 fell 9.4%. In the new build, enabling hybrid added 9.52 µs (+7.9%)
to the Fast mean and 39.63 µs (+14.6%) to its p95. For Efficient it
added 3.32 µs (+0.6%) to the mean. Hybrid recovered 105 additional
exact phone spans, 104 of them on Gretel.

| Job | Previous deterministic | New deterministic | Change | Previous hybrid | New hybrid |
| --- | ---: | ---: | ---: | ---: | ---: |
| Phone only mean | 26.75 | 12.42 | -53.6% | 19.83 | 18.53 |
| Phone only p95 | 64.13 | 38.12 | -40.5% | 47.71 | 49.48 |
| Fast mean | 132.07 | 120.55 | -8.7% | 143.19 | 130.07 |
| Fast p95 | 299.60 | 271.35 | -9.4% | 447.67 | 310.98 |
| Fast worker mean | 155.62 | 142.77 | -8.3% | 158.50 | 145.03 |
| Fast worker p95 | 317.44 | 295.29 | -7.0% | 330.44 | 321.04 |
| Efficient mean | 597.48 | 576.58 | -3.5% | 607.49 | 579.90 |
| Efficient p95 | 1,368.21 | 1,322.79 | -3.3% | 1,399.46 | 1,323.94 |

Times are microseconds per document. Change compares the two deterministic
builds. All four columns were measured in this experiment. The Fast worker
receives one text at a time, keeping the dataset and previous results
outside the analyzer process. Its timer excludes message transfer.

## Accuracy

| Dataset | Documents | Phones | Deterministic F1 | Hybrid F1 |
| --- | ---: | ---: | ---: | ---: |
| Gretel | 5,000 | 904 | 76.27% | 84.40% |
| Generated large | 648 | 122 | 99.17% | 99.17% |
| Nemotron | 500 | 131 | 75.50% | 75.50% |
| Synth v2 | 1,500 | 92 | 98.34% | 98.90% |
| Pooled | 7,648 | 1,249 | 79.91% | 85.59% |

Both versions produced exactly the same ordered phone offsets for each
policy on every document. This includes false positives and partial hits.
Each exact hit requires both UTF-8 byte offsets to match the annotation.
F1 is pooled across annotations. The [original comparison](README.md#exact-phone-detection)
explains why the hybrid accuracy improvement is concentrated in Gretel.

A separate comparison checked the full phone recognizer results including
metadata and explanations on all four datasets and 4,704 generated cases.
The cases combined Unicode text, contact labels, IDs, dialing prefixes,
multiple numbers, extensions and adjacent fields.

## Latency by dataset

Each pair shows mean / p95 in microseconds. The last column uses hybrid
mode in the new build.

| Dataset | Job | Previous deterministic | New deterministic | Mean change | New hybrid |
| --- | --- | ---: | ---: | ---: | ---: |
| Gretel | Phone only | 32.20 / 65.54 | 15.68 / 41.69 | -51.3% | 24.03 / 55.42 |
| Gretel | Fast | 135.66 / 247.02 | 120.35 / 228.48 | -11.3% | 133.61 / 258.71 |
| Gretel | Fast worker | 166.24 / 287.42 | 150.83 / 272.85 | -9.3% | 156.63 / 290.96 |
| Gretel | Efficient | 612.36 / 1,178.90 | 584.99 / 1,125.29 | -4.5% | 596.05 / 1,163.98 |
| Generated large | Phone only | 6.87 / 46.29 | 5.07 / 31.96 | -26.2% | 5.65 / 37.81 |
| Generated large | Fast | 60.63 / 142.83 | 58.31 / 132.98 | -3.8% | 59.78 / 134.98 |
| Generated large | Fast worker | 86.79 / 192.83 | 82.99 / 181.23 | -4.4% | 74.79 / 173.27 |
| Generated large | Efficient | 305.20 / 508.17 | 302.96 / 500.06 | -0.7% | 302.79 / 502.50 |
| Nemotron | Phone only | 42.30 / 77.79 | 17.14 / 36.62 | -59.5% | 23.99 / 55.29 |
| Nemotron | Fast | 346.22 / 762.67 | 310.65 / 726.94 | -10.3% | 334.56 / 758.90 |
| Nemotron | Fast worker | 352.76 / 741.52 | 320.37 / 687.27 | -9.2% | 333.08 / 707.60 |
| Nemotron | Efficient | 1,617.52 / 3,552.31 | 1,596.66 / 3,646.67 | -1.3% | 1,566.29 / 3,456.17 |
| Synth v2 | Phone only | 8.54 / 33.23 | 3.31 / 12.77 | -61.2% | 3.95 / 15.56 |
| Synth v2 | Fast | 80.96 / 196.56 | 82.06 / 155.48 | +1.4% | 72.08 / 143.00 |
| Synth v2 | Fast worker | 84.36 / 154.79 | 80.16 / 136.52 | -5.0% | 74.34 / 133.60 |
| Synth v2 | Efficient | 323.28 / 625.96 | 322.64 / 632.92 | -0.2% | 316.84 / 625.10 |

The isolated recognizer improved on all four datasets. Fast mean latency
on Synth v2 increased by 1.4% while its p95 fell by 20.9%. Efficient p95
increased by 2.7% on Nemotron and 1.1% on Synth v2. End-to-end results
include unrelated recognizers and garbage collection. Small differences
can be sensitive to caller heap size and run order. The hybrid columns
provide a comparison with a different detection policy. The paired
deterministic columns measure the effect of changing the default path.

## Method

The harness ran four rounds of four configurations. Each occupied every
position once. Every run used a fresh VM, six schedulers and one caller
on an Apple M4 Max. The runtime and datasets were prepared outside the
timer. Each job warmed up on 40 documents per dataset. Tables use the
median of each statistic across rounds. Pooled percentiles use all
documents in a round. These results measure warm single-caller analysis.

The isolated job calls the phone recognizer directly. Full analysis jobs
request person, location, email, phone, US SSN, credit card, IP address and
date/time with `include_text: false` and `telemetry: false`. Only phone
accuracy is scored. Efficient uses one native spaCy worker.

## Reproduce

Follow the [original environment setup](README.md#reproduce) for the
datasets and native assets. Compile this checkout and the separate
`7db7b91` baseline with `MIX_ENV=test`. From the candidate root run

```sh
export BASELINE=/absolute/path/to/baseline
python3 -B eval/phone_hybrid/optimize.py --deterministic > .cache/deterministic.json
```

Use `--score-only` to recheck the cached runs. The [aggregate results](deterministic.json)
contain the shared input hash, accuracy, execution order and timings.
`old_off` and `new_off` are deterministic. `old` and `new` use hybrid.
Per-dataset latency arrays contain the mean and p95 in that order.
