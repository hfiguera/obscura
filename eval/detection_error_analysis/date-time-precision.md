# Date and time precision

## Error analysis

We used the 5,000 synthetic English documents in the Gretel validation
split for development. We compared Fast on PR #52 (`fc62a22`) and this
change (`39439bc`). Of 250 predictions that overlapped a date/time label
without matching it exactly, 134 omitted a full weekday, 52 omitted a
clock after a named date and 62 came from splitting 31 slash timestamps
into two predictions each. Two existing ISO timestamps extended past
the annotated date.

| Fast date/time predictions | PR #52 | This change |
| --- | ---: | ---: |
| Exact / predictions | 3,444 / 4,373 | 3,658 / 4,342 |
| Precision | 78.76% | 84.25% |
| Recall on 3,823 dates and times | 90.09% | 95.68% |
| Non-exact overlaps | 250 | 5 |
| No overlap with an annotation | 679 | 679 |
| Date/time bytes under predictions | 39,561 | 41,288 |
| Bytes outside date/time labels under predictions | 7,644 | 7,697 |

The [boundary rules](../../docs/recognizers.md#dates-and-times) recovered
134 dates with weekdays, 49 named timestamps and 31 slash timestamps.
No prior exact date/time match or predicted byte was lost. Three remaining
labels include trailing whitespace. The two ISO cases are unchanged.
The 53 additional bytes outside date/time labels came from extending six
existing predictions without a matching annotation.

The 679 unmatched predictions include 370 calendar-valid year-first dash
dates and 49 zoned ISO timestamps. Missing labels can penalize useful
detections. We retained these matches and left ambiguous new formats
such as dotted year-first dates for separate study.

To reproduce this analysis, use [the existing preparation script](../efficient/prepare_accuracy.py)
and only its `development.json` output. Run `Obscura.analyze/2` with
`profile: :fast` on each text and keep the `:date_time` results. Compare
the start and end byte offsets to the corresponding expected label,
counting exact matches first. Compare the unions of date/time prediction
ranges per document for byte totals. These diagnostics measure analyzer
spans. The release replay below measures actual replacements separately.

## Release sample replay

We repeated the [PR #51 comparison](../release_candidate/README.md)
on the same 1,024 documents. This sample is now a regression check.
The v0.2.0 tag and PR #52 main reproduced their prior results.
We kept the source documents, label mapping, scorer and model caches
fixed. The hybrids used Emily GPU with fallback disabled.

All profiles gained **36 exact date/time matches** and lost no exact
matches in any label. Date/time precision rose from 79.66% (705/885)
to 84.49% (741/877). Recall rose from 89.81% to 94.39% on 785 labels.
All 36 previously partial date/time spans are now fully protected.
742 are fully protected and 43 remain exposed. The count of date/time
predictions without any annotation overlap stayed at 135.

Each profile changed 36 documents and protected 263 additional annotated
bytes. No profile exposed a previously protected annotated byte against
either main or v0.2.0. One extended prediction in one document added eight
bytes of replacement outside annotations per profile.

| Profile | Pooled precision | Recall | F1 | Fully protected / 4,127 | Outside bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 83.16 → 85.58% | 55.11 → 56.46% | 66.29 → 68.03% | 1,518 → 1,554 | 2,832 → 2,840 |
| Efficient | 67.02 → 68.48% | 70.82 → 72.16% | 68.87 → 70.28% | 2,073 → 2,109 | 4,123 → 4,131 |
| Balanced | 72.94 → 74.56% | 70.41 → 71.75% | 71.65 → 73.13% | 1,996 → 2,032 | 3,813 → 3,821 |
| Accurate | 72.94 → 74.56% | 70.41 → 71.75% | 71.65 → 73.13% | 1,996 → 2,032 | 3,813 → 3,821 |

Arrows compare PR #52 to this change. Strict scoring uses 2,680 mapped
annotations. Fast now exceeds v0.2.0's 84.59% precision and 51.42% recall.
Fast and Efficient pass all four replay checks. Each hybrid exceeds the
original outside-label limit by **42 bytes**, up from 34. Growth against
v0.2.0 is 2,285 bytes out of 224,387 input bytes. The one-point limit
permits 2,243 whole bytes. Audit excess replacement before v0.3.0 and
use a new sample for the next blind assessment.

To reproduce, follow the [sample instructions](../release_candidate/README.md#reproduce)
and run `eval/release_candidate/run.exs` in separate checkouts of
`95c0290`, `fc62a22` and `39439bc`. Verify the sample digest and each
revision, then use [compare](../release_candidate/score.py) per profile
with each reference and the candidate. The original CLI pins older
revisions. Keep all individual inputs and predictions local.

## Development benchmarks and tests

An initial rule included full weekdays on both month-first and day-first
dates. In the Nemotron development set it extended one day-first label
by eight bytes, losing one exact match on every profile. We kept the
existing day-first boundary. Only month-first dates gained full weekday
support. The narrower rule gave identical date/time predictions on the
5,000 development documents and identical predictions and replacements
on the 1,024-document replay.

The [detection error benchmark](README.md#reproduce) reproduced PR #52's
aggregate results across all four profiles and all three datasets.
Each profile retained 594 exact date/time matches and 597 date/time
predictions for 782 annotations. That is 99.50% precision and 75.96%
recall. The 188 remaining dates and times were exposed.

The separate public redaction and eight-label precision benchmark also
matched PR #52. Per profile, the three datasets contain 2,648 documents,
7,378 supported annotations and 8,933 total annotations. The eight-label
request excludes dates and times.

| Profile | Default precision | Default recall | Eight-label precision | Fully protected | Uncovered bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 85.32% | 47.41% | 88.48% | 3,727 | 64,376 |
| Efficient | 72.06% | 62.61% | 67.76% | 5,569 | 45,255 |
| Balanced | 79.11% | 69.79% | 78.66% | 5,804 | 40,937 |
| Accurate | 78.99% | 70.05% | 78.47% | 5,823 | 40,724 |

All 3,224 operator cases and 1,408 generated privacy cases passed.
The [independent check](../independent_privacy/README.md) reported no
newly exposed annotated bytes against either reference in 512 documents.
All 256 probes passed. The differential run found zero regressions in
24,576 cases and all 11,008 callback isolation cases passed.

A clean checkout passed `mix ci.base` with spaCy (1,153 checks) and
`mix test --warnings-as-errors` without it (1,147). The 17 optional model
tests, three real-model smoke evaluations and six Python scorer tests
passed separately. ExDoc still warns about the hidden
`Obscura.Internal.CoverageSpan.t()` type.

The sustained-load test initially reported a duration stop after both
requests completed during concurrent model jobs. It passed in isolation.
The full suite on the final revision passed both in CI and with the
original seed (611576) after model work finished. Security checks passed
at seeds 101, 202 and 303. No test timeouts or thresholds changed.

## Latency

We alternated PR #52 and the candidate over eight pairs per profile on
an Apple M4 Max with six BEAM schedulers. Each run used one caller,
32 warm-up inputs and the same 192-document workload. Fast processed
7,680 requests per run, Efficient 960 and each Emily GPU profile 192.
The table shows the median of each revision's eight measurements.

| Profile | p50 before → after | p50 change | p95 before → after | p95 change |
| --- | ---: | ---: | ---: | ---: |
| Fast | 115.5 → 115.5 µs | 0.00% | 527.5 → 528 µs | +0.09% |
| Efficient | 401.5 → 412 µs | +2.62% | 1,979.5 → 2,030.5 µs | +2.58% |
| Balanced | 17.059 → 17.081 ms | +0.13% | 18.535 → 18.545 ms | +0.05% |
| Accurate | 53.810 → 51.591 ms | −4.12% | 82.713 → 81.087 ms | −1.97% |

No median p95 exceeded the 10% regression threshold. Efficient p95 rose
in six of eight pairs. Accurate p95 ranged from 43.26 to 104.71 ms on
main and 43.61 to 112.24 ms on the branch. Its lower median does not
establish a speedup. Percentages use unrounded measurements.

To repeat the timings, run
`mix run eval/redaction_coverage/performance.exs PROFILE 1 OUTPUT` on
each checkout with identical offline model caches. Alternate which
revision runs first and keep other model jobs idle.
