# Reusing name tokens and postal records

This comparison uses `b74b4ba775e343a12a493dc21e1f428879dae4fc` as its
baseline. Both builds include the [previous scanning optimizations](README.md).
The new build combines two changes.

* Person Name indexes words once, then uses the same byte ranges inside
  context windows. It fills in punctuation between words, including
  escaped quotes, and handles initials and titles ending in a period.
  ASCII documents use the ASCII subset of the word grammar.
* The analyzer shares inline postal records when both built-in Address
  and Location are active. It keeps the recognizers in their original
  positions and passes each only the records for its input. A document
  without a colon or comma skips the inline address regex. Standalone
  recognizers still extract their own records. No input is cached across
  requests or added to callback options.

## Results

Elapsed time in microseconds per document, baseline → candidate. Negative
changes mean lower latency. Pooled statistics weight each document equally.

| Profile | Mean | Change | p50 | p95 | p95 change |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 163.40 → 159.30 | -2.5% | 113.50 → 109.12 | 515.00 → 483.52 | -6.1% |
| Efficient | 647.02 → 632.37 | -2.3% | 496.40 → 483.75 | 1,749.96 → 1,729.33 | -1.2% |

Fast mean latency fell in five of six pairs. Efficient mean latency fell
in all six. The smallest changes are close to run-to-run variation.
Efficient on Nemotron had a 0.1% higher mean and 1.2% higher p95.
Other datasets showed a decrease in both metrics for both profiles.

| Dataset | Profile | Mean | Change | p95 | p95 change | F1 in both builds |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Gretel | Fast | 181.08 → 178.06 | -1.7% | 640.88 → 639.88 | -0.2% | 69.66% |
| Gretel | Efficient | 672.76 → 659.97 | -1.9% | 1,677.23 → 1,635.65 | -2.5% | 71.11% |
| Generated large | Fast | 86.68 → 80.89 | -6.7% | 199.58 → 197.92 | -0.8% | 68.68% |
| Generated large | Efficient | 344.36 → 331.49 | -3.7% | 584.02 → 581.38 | -0.5% | 72.53% |
| Nemotron | Fast | 363.68 → 344.71 | -5.2% | 799.06 → 778.14 | -2.6% | 54.48% |
| Nemotron | Efficient | 1,688.36 → 1,689.83 | +0.1% | 3,788.25 → 3,832.08 | +1.2% | 62.75% |
| Synth v2 | Fast | 68.22 → 65.05 | -4.6% | 131.25 → 122.21 | -6.9% | 63.94% |
| Synth v2 | Efficient | 338.51 → 311.72 | -7.9% | 666.65 → 594.83 | -10.8% | 67.94% |

Across all 7,648 documents and 20,417 supported annotations, pooled
exact-match F1 remained **67.01% for Fast** and **69.84% for Efficient**.
The runner verified that every ordered result list matched its profile's
baseline across all repetitions, including scores, metadata and coverage.
All 14 types were requested and scored. Datasets vary in label coverage,
so predictions of unannotated types count as false positives. The Gretel
split labels eight types.

## Checks and method

In a separate comparison of the old and new tokenizers, context boundaries,
tokens and final name results matched for the 1,671 windows in the benchmark
and 11,213 windows in 12,000 generated documents. The generated cases
included initials, honorifics, combining marks, quotes, whitespace,
apostrophes and markup. An independent trace on 102 documents verified
one inline postal lookup per document with both entities selected, in
single and batch analysis, with and without parallel recognizers.

The [benchmark runner](run.exs) measures warm `Obscura.analyze/2` on one
caller, six schedulers and one native spaCy worker for Efficient. Each of
six pairs used two fresh VMs on an Apple M4 Max. Build order alternated.
Each job warmed up on 60 documents per dataset, with `include_text: false`,
`telemetry: false` and the default phone policy. Each statistic is the median
of the six run statistics. The pooled percentiles use the combined document
durations within each run. Small differences may reflect run-to-run variation.
Timing covers the combined changes and excludes model startup, batch calls
and redaction.

## Reproduce

Follow the [environment setup](README.md#reproduce) with a separate
`b74b4ba` checkout as `BASELINE`. Compile each checkout in the test
environment. From the candidate checkout run the following.

```sh
python3 -B eval/shared_scanning/bench.py --reuse > .cache/person-postal-report.json
```

Add `--score-only` to recheck the private runs in `.cache/person-postal`.
The [aggregate results](reuse.json) include the input hash, all entity
types, run order, per-run means and exact detection counts.
