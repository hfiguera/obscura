# Date and time coverage

We compared the [date and time rules](../../docs/recognizers.md#dates-and-times)
with PR #48 at `3123b1b`. Each stable profile processed the same 2,648
synthetic documents containing 8,933 annotated spans. Strict matches
require the correct label and exact source byte offsets. Coverage measures
the union of bytes replaced by `Obscura.redact/2`.

## Detection and redaction

All four profiles fully redacted **172 additional dates and times**.
Each new prediction matched the exact annotation. The same three existing
date predictions overlapped URL annotations. No other entity's detection
or coverage counts changed.

| Date and time metric | PR #48 | This change |
| --- | ---: | ---: |
| Exact matches and fully covered spans | 422 / 782 | 594 / 782 |
| Exposed spans | 360 | 188 |
| Partially covered spans | 0 | 0 |
| Uncovered bytes | 3,388 | 1,383 |
| Strict precision | 99.29% | 99.50% |
| Strict recall | 53.96% | 75.96% |
| Strict F1 | 69.93% | 86.15% |

The additional matches comprise 31 local ISO timestamps, 32 day-first
numeric dates, 30 dates with English month names, four compact dates and
75 clock times or ranges. All gains came from the Nemotron selection.
The other two development selections showed no change. The 188 remaining
misses include 67 four-digit values. A standalone year or an eight-digit
identifier can be ambiguous, so the rules leave bare years alone and
require an explicit date cue for compact dates.

## Effect on all labels

| Profile | Strict precision | Fully covered spans | Documents with a gap | Bytes replaced outside annotations |
| --- | ---: | ---: | ---: | ---: |
| Fast | 84.67% → 85.32% | 3,555 → 3,727 | 1,700 → 1,698 | 520 → 520 |
| Efficient | 71.29% → 72.06% | 5,397 → 5,569 | 1,335 → 1,327 | 2,113 → 2,113 |
| Balanced | 78.54% → 79.11% | 5,632 → 5,804 | 1,216 → 1,207 | 2,516 → 2,516 |
| Accurate | 78.42% → 78.99% | 5,651 → 5,823 | 1,213 → 1,203 | 2,516 → 2,516 |

Precision uses the default 14-label request. We compared source ranges
on the 128 documents with changed date or time matches. Each profile
protected 2,005 additional annotated bytes, exposed no previously protected
annotated bytes and replaced no additional bytes outside annotations.
Many documents still contain gaps in other labels.

The public redaction evaluation agreed with the detection error benchmark
on per-entity coverage, replacement bytes and documents with gaps in all
12 combinations of profiles and datasets. The separate eight-label
precision check excludes dates and times. Its exact match and prediction
counts remained unchanged for every profile.

To reproduce the aggregate results, run both commands in the
[benchmark instructions](README.md#reproduce) on both revisions. To check
for lost coverage, compare the union of replacement ranges against the
annotated source ranges in each document.

## Privacy checks

All 3,224 operator cases and 1,408 generated holdout cases passed. The
[independent check](../independent_privacy/README.md) covered 512 documents
with 4,619 annotations. Each profile fully protected two additional spans
compared with PR #48. Partial counts and bytes replaced outside annotations
stayed unchanged. No previously protected annotated byte became visible
against either historical reference. All 256 operator probes passed.

The independent gain was small. The development results reflect the
specific date and clock formats in these synthetic datasets. Many other
annotations remain exposed, including labels outside the default request.

## Latency

We compared end-to-end redaction with one caller on Apple Silicon using
the same 192 documents. Each pair of runs alternated which revision ran
first. Fast processed 7,680 requests per run, Efficient processed 960 and
the GPU profiles processed 192 each. Balanced and Accurate used Emily
without fallback.

Each cell shows the median of eight runs per revision. Percentage changes
use unrounded measurements.

| Profile | p50 before → after | p95 before → after | p95 change |
| --- | ---: | ---: | ---: |
| Fast | 117 → 117 µs | 525.5 → 532 µs | +1.24% |
| Efficient | 405 → 410 µs | 2,006 → 2,005.5 µs | −0.02% |
| Balanced | 21.26 → 20.52 ms | 27.43 → 27.15 ms | −1.00% |
| Accurate | 41.48 → 40.56 ms | 61.82 → 56.98 ms | −7.83% |

Fast p95 increased in six of eight pairs. Efficient p50 rose 5.27% in
the first four pairs and 1.23% across all eight. GPU results varied
substantially between runs. For example, Accurate p95 on the branch ranged
from 44.15 to 71.23 ms, so the lower median does not establish a speedup.

The recognizer skips pattern groups when their expected separators or
digits are absent. A second detection run with this optimization produced
identical aggregate results. The recognizer returned identical spans for
all 2,648 development and 512 independent documents before and after the
optimization.

To repeat these timings, run
`mix run eval/redaction_coverage/performance.exs PROFILE 1 OUTPUT`
for each profile on both revisions using the same offline model setup.
