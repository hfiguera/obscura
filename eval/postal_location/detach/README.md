# Selective binary detachment for batch ingestion

The previous branch is `e0e0d26`, the release is v0.5.1 (`15c957f`) and
the implementation is `f01aa62`. The [GC investigation](../workers/batch/README.md)
explains why a small slice of a large JSON document can put pressure on a
batch worker's garbage collector.

## What changed

- `Obscura.analyze_many/2` and the Analyzer facade detach borrowed input
  strings after validation and before grouping, building NLP artifacts or
  spawning recognizers. A batch of independent strings reuses the input list.
- The [batch caller](ingest.exs) detaches each borrowed text in the owner
  before dispatching work. Gold labels are unchanged. The previous and
  release callers pass the original slices, and the new caller opts in via
  `--detach`. This is an application-side change for loops over
  `Obscura.redact/2`. A library upgrade alone cannot release references
  already captured in the caller's batch.
- The single-document APIs, recognizer rules and process settings are
  unchanged. Copying can temporarily increase memory use while the original
  input is still live. See [batch handling](../../../docs/model-backed-recognition.md#batch-analysis)
  for a caller example.

## Summary

- In 32-document analysis calls the current implementation reduced pooled
  latency against the previous branch by 6.9% cold and 10.5% warm for Fast,
  and by 11.5% cold and 9.9% warm for Efficient. These numbers are specific
  to the JSON-backed slices in this workload. Independent input strings
  have no backing buffer to release.
- Efficient benefited consistently when a worker kept the batch. Pooled
  redaction was faster in six of six rounds. The largest percentage
  improvements were on Synth v2 and Generated Large. On Generated Large
  the new median remained roughly 2% above the release. Fast pooled
  redaction won only three rounds here. It slowed slightly on Synth v2
  and Nemotron.
- Efficient single-request redaction was essentially flat in cold workers.
  The warm worker was faster in six rounds. No model or recognizer changed.
  Callers already providing independent strings should not assume these
  gains apply to their workloads.

## Bytes copied

The [ownership audit](audit.exs) checks that the new caller and the native
path produce the same byte strings, in order, without a remaining larger
backing binary. In the per-dataset buffers, 3,624 of 7,648 texts needed
copies. Their 715,083 bytes represent 42.5% of the text bytes. This is copy
volume and does not measure the worker's resident memory.

| Dataset | Texts | Detached | Bytes copied | Text bytes |
| --- | ---: | ---: | ---: | ---: |
| Generated Large | 648 | 116 | 8,975 | 44,353 |
| Synth v2 | 1,500 | 510 | 58,575 | 127,496 |
| Nemotron | 500 | 192 | 102,555 | 427,074 |
| Gretel | 5,000 | 2,806 | 544,978 | 1,083,077 |

## Measurement

All 7,648 documents, all 14 entities, default resolution and deterministic
phones. Elixir 1.20.5, OTP 29.2.1, Apple M4 Max, six schedulers, one request
at a time, offline CPU spaCy, telemetry off and `include_text: false`.
Each build runs in a fresh VM per trial. Efficient's model is prepared before
timing. No measurements include startup, task creation, message transfer or
JSON decoding.

Times are µs per document unless specified. We report the median of trial
means and the median of trial p95s. Pooled trial means include all documents
once, so Gretel contributes 5,000 of 7,648. Negative deltas mean lower latency.
Wins count rounds with a lower mean than the previous branch. Small
differences can reflect run variation. [Aggregate results](results.json)
include individual means and the order of every trial.

## Redaction with a retained batch

Each dataset is decoded from its own JSON buffer in a fresh VM, matching
the earlier Generated Large experiment. A Task captures the rows, including
annotations, handles 60 warmups and then accumulates durations for one
`redact/2` call per document. Each of the six build orders runs once.
The preparation column measures detaching the rows once per dataset in the
parent. The inclusive column amortizes preparation over all timed documents.
The pooled preparation value sums the four batches per round.

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | Prep µs/batch | New incl. prep | p95 branch → new | Wins |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 94.1 | 89.4 | 78.7 | −11.9% | −16.3% | 653.1 | 79.7 | 196.0 → 195.4 | 5/6 |
| Fast | Synth v2 | 81.2 | 64.5 | 66.0 | +2.3% | −18.7% | 731.5 | 66.5 | 131.2 → 127.8 | 2/6 |
| Fast | Nemotron | 371.9 | 367.0 | 368.4 | +0.4% | −0.9% | 684.5 | 369.9 | 803.2 → 770.5 | 2/6 |
| Fast | Gretel | 141.0 | 141.1 | 139.4 | −1.2% | −1.2% | 1,651.6 | 139.7 | 270.8 → 269.7 | 4/6 |
| Fast | Pooled | 140.7 | 136.8 | 134.7 | −1.5% | −4.3% | 3,785.8 | 135.2 | 315.6 → 314.9 | 3/6 |
| Efficient | Generated Large | 320.0 | 348.8 | 326.3 | −6.5% | +2.0% | 653.1 | 327.6 | 610.0 → 574.4 | 6/6 |
| Efficient | Synth v2 | 353.0 | 346.1 | 306.2 | −11.5% | −13.3% | 731.5 | 306.7 | 660.0 → 586.2 | 6/6 |
| Efficient | Nemotron | 1,691.5 | 1,690.4 | 1,640.9 | −2.9% | −3.0% | 684.5 | 1,642.3 | 3,756.0 → 3,833.2 | 4/6 |
| Efficient | Gretel | 591.3 | 590.7 | 590.4 | −0.1% | −0.2% | 1,651.6 | 590.7 | 1,124.4 → 1,115.1 | 3/6 |
| Efficient | Pooled | 593.3 | 593.4 | 579.6 | −2.3% | −2.3% | 3,785.8 | 580.1 | 1,354.8 → 1,338.1 | 6/6 |

## Redaction with one document at a time

The parent keeps the corpus and timings. A disposable process primes shared
caches. Cold measures a fresh worker's first request. Warm reuses a worker
per dataset and profile after 60 untimed calls. Both modes use the same
receive loop. The order alternates across six trials. The input corpus is
decoded as a single JSON object as in the [worker comparison](../workers/README.md).
Only the API call is timed. This tests the effect of sending an independent
string when the worker never receives the rest of the batch.

### Cold

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 branch → new | Wins |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 88.7 | 88.3 | 86.4 | −2.2% | −2.7% | 221.2 → 220.2 | 6/6 |
| Fast | Synth v2 | 75.5 | 74.2 | 73.1 | −1.5% | −3.1% | 138.1 → 137.0 | 4/6 |
| Fast | Nemotron | 354.8 | 368.1 | 353.1 | −4.1% | −0.5% | 771.9 → 753.6 | 5/6 |
| Fast | Gretel | 159.0 | 159.5 | 154.7 | −3.0% | −2.7% | 296.8 → 289.2 | 5/6 |
| Fast | Pooled | 149.6 | 151.4 | 146.3 | −3.4% | −2.2% | 330.9 → 321.9 | 4/6 |
| Efficient | Generated Large | 337.4 | 340.0 | 334.9 | −1.5% | −0.8% | 595.2 → 598.0 | 5/6 |
| Efficient | Synth v2 | 323.8 | 325.5 | 321.6 | −1.2% | −0.7% | 626.1 → 617.6 | 4/6 |
| Efficient | Nemotron | 1,634.2 | 1,626.5 | 1,629.9 | +0.2% | −0.3% | 3,596.3 → 3,645.2 | 2/6 |
| Efficient | Gretel | 621.8 | 616.4 | 619.0 | +0.4% | −0.5% | 1,152.0 → 1,174.3 | 2/6 |
| Efficient | Pooled | 607.3 | 603.3 | 604.5 | +0.2% | −0.5% | 1,378.6 → 1,377.8 | 3/6 |

### Warm

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 branch → new | Wins |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 87.6 | 86.1 | 85.7 | −0.5% | −2.2% | 217.8 → 215.3 | 6/6 |
| Fast | Synth v2 | 74.1 | 72.9 | 71.0 | −2.6% | −4.2% | 137.4 → 135.6 | 4/6 |
| Fast | Nemotron | 352.1 | 347.3 | 343.4 | −1.1% | −2.5% | 739.9 → 738.7 | 4/6 |
| Fast | Gretel | 157.9 | 155.8 | 150.3 | −3.5% | −4.8% | 292.0 → 283.5 | 4/6 |
| Fast | Pooled | 148.1 | 147.6 | 144.0 | −2.4% | −2.7% | 323.7 → 317.7 | 4/6 |
| Efficient | Generated Large | 334.6 | 337.9 | 335.8 | −0.6% | +0.4% | 597.6 → 596.5 | 4/6 |
| Efficient | Synth v2 | 320.6 | 317.8 | 312.5 | −1.7% | −2.5% | 610.4 → 602.5 | 4/6 |
| Efficient | Nemotron | 1,630.5 | 1,645.4 | 1,599.1 | −2.8% | −1.9% | 3,640.2 → 3,583.0 | 6/6 |
| Efficient | Gretel | 617.0 | 627.5 | 606.9 | −3.3% | −1.6% | 1,184.6 → 1,135.0 | 6/6 |
| Efficient | Pooled | 601.3 | 609.2 | 592.7 | −2.7% | −1.4% | 1,394.9 → 1,358.7 | 6/6 |

## Native batch analysis

Each call to `analyze_many/2` receives up to 32 documents, including the
short final chunk. Every build receives the original slices. The new
library's validation and detachment are included in the call. Cold uses
one fresh process per chunk. Warm uses two warmup chunks and reuses the
process. We rotate build order over three rounds. Time per document is the
sum of call times divided by the document count. The p95 is for a complete
call. These measurements exclude anonymization.

### Cold

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 µs/call branch → new |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 80.1 | 79.1 | 74.7 | −5.5% | −6.8% | 3,065.9 → 2,825.6 |
| Fast | Synth v2 | 65.8 | 64.8 | 60.7 | −6.2% | −7.7% | 2,416.3 → 2,227.9 |
| Fast | Nemotron | 351.6 | 351.4 | 325.3 | −7.4% | −7.5% | 19,652.8 → 18,453.5 |
| Fast | Gretel | 148.6 | 145.7 | 136.1 | −6.6% | −8.4% | 5,452.4 → 5,039.3 |
| Fast | Pooled | 139.5 | 137.6 | 128.1 | −6.9% | −8.2% | 7,992.9 → 7,437.2 |
| Efficient | Generated Large | 354.3 | 351.4 | 312.8 | −11.0% | −11.7% | 12,259.6 → 10,892.6 |
| Efficient | Synth v2 | 337.1 | 339.8 | 291.7 | −14.1% | −13.5% | 12,058.3 → 10,440.5 |
| Efficient | Nemotron | 1,707.9 | 1,741.4 | 1,546.7 | −11.2% | −9.4% | 101,958.6 → 91,595.1 |
| Efficient | Gretel | 646.8 | 648.2 | 576.7 | −11.0% | −10.8% | 24,947.9 → 21,708.0 |
| Efficient | Pooled | 633.8 | 636.7 | 563.6 | −11.5% | −11.1% | 39,093.7 → 34,553.9 |

### Warm

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 µs/call branch → new |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 78.3 | 78.0 | 73.2 | −6.1% | −6.4% | 2,999.8 → 2,822.8 |
| Fast | Synth v2 | 65.3 | 64.6 | 60.3 | −6.6% | −7.7% | 2,394.1 → 2,239.5 |
| Fast | Nemotron | 346.8 | 347.9 | 322.9 | −7.2% | −6.9% | 19,158.2 → 18,367.0 |
| Fast | Gretel | 148.5 | 154.4 | 134.9 | −12.6% | −9.2% | 6,013.0 → 4,998.0 |
| Fast | Pooled | 138.9 | 142.9 | 128.0 | −10.5% | −7.9% | 8,303.7 → 7,380.2 |
| Efficient | Generated Large | 350.3 | 348.1 | 307.8 | −11.6% | −12.1% | 12,116.4 → 10,640.5 |
| Efficient | Synth v2 | 330.5 | 331.6 | 287.5 | −13.3% | −13.0% | 12,017.3 → 10,246.2 |
| Efficient | Nemotron | 1,722.6 | 1,738.9 | 1,560.8 | −10.2% | −9.4% | 101,878.7 → 93,251.9 |
| Efficient | Gretel | 643.5 | 637.9 | 571.3 | −10.4% | −11.2% | 23,902.3 → 21,385.0 |
| Efficient | Pooled | 627.9 | 626.1 | 564.4 | −9.9% | −10.1% | 38,865.3 → 35,477.2 |

## Accuracy and coverage

Each arrow compares the release to the new implementation. Previous and
new results match. Exact F1 requires the same type and both UTF-8 byte
offsets, over 20,417 supported labels. Location metrics use 2,975 labels.
Full coverage uses actual replacement ranges across all 21,972 labels,
including unsupported types. Outside bytes can be false positives or
unlabeled sensitive text.

| Profile | Dataset | Supported F1 % | Location F1 % | Fully covered locations | Fully covered labels | Extra labeled bytes | Extra outside bytes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 68.68 → 69.04 | 69.47 → 70.17 | 223 → 227 | 1132 → 1142 | 115 | 0 |
| Fast | Synth v2 | 63.94 → 63.93 | 53.79 → 53.92 | 156 → 158 | 1372 → 1376 | 154 | 0 |
| Fast | Nemotron | 54.48 → 55.76 | 0.49 → 16.33 | 4 → 37 | 1293 → 1333 | 382 | 0 |
| Fast | Gretel | 69.66 → 69.32 | 0.11 → 1.35 | 54 → 72 | 8079 → 8099 | 1311 | 312 |
| Fast | Pooled | 67.01 → 66.97 | 21.98 → 24.08 | 437 → 494 | 11876 → 11950 | 1962 | 312 |
| Efficient | Generated Large | 72.53 → 72.72 | 71.32 → 71.39 | 308 → 309 | 1475 → 1483 | 73 | 2 |
| Efficient | Synth v2 | 67.94 → 67.95 | 60.69 → 60.86 | 321 → 322 | 1984 → 1992 | 133 | 0 |
| Efficient | Nemotron | 62.75 → 62.99 | 70.11 → 71.13 | 281 → 289 | 2136 → 2154 | 84 | 47 |
| Efficient | Gretel | 71.11 → 70.95 | 15.09 → 15.45 | 388 → 407 | 10151 → 10171 | 582 | 153 |
| Efficient | Pooled | 69.84 → 69.78 | 37.77 → 38.09 | 1298 → 1327 | 15746 → 15800 | 872 | 202 |


Against the previous branch, both profiles have zero changed predictions
or replacement ranges, including the 320 controls. The separate 24 postal
controls also match. The earlier postal changes preserved all exact matches
and all previously covered labeled bytes relative to v0.5.1. They improved
location F1 and coverage, while added false positives against these labels
slightly reduced overall F1.

The scorer checks complete ordered analysis and redaction hashes per
document across cold, warm and retained-batch execution. It also checks
each build against the [earlier single-document replay](../workers/results.json).
The native batch replay hashes each list of spans paired with the result
of applying `anonymize/3` to those spans. That workflow is compared across
worker modes and builds independently, since `redact/2` can retain extra
overlapping candidates for protection.

Efficient custom-operator callback traces were identical on all three
builds. In this separate check, 117 of 688 cases differed from the Fast
expectations and 104 included unexpected values. This pre-existing limitation
remains relevant for custom operators that read source values.

The implementation passed `mix ci.base` in an isolated checkout with 1,359
tests, properties and doctests, 17 exclusions, 24,576 Fast differential
cases and 11,008 Fast callback isolation checks.

## Reproduction

Use the [worker setup](../workers/README.md#reproduction). Compile clean
worktrees with MIX_ENV=test and set RELEASE to the path of `15c957f`,
BRANCH to `e0e0d26`, and NEW to `f01aa62`. Set WORK to a new private
directory. Run this from the checkout containing the report.

```sh
export MIX_ENV=test ERL_FLAGS="+S 6:6"
python3 eval/postal_location/detach/bench_detach.py \
  "$RELEASE" "$BRANCH" "$NEW" "$WORK" > results.json
```

Use `--score-only` with the same worktrees and private directory to repeat
the checks and aggregation. Keep the raw replay and all per-document
timings local.
