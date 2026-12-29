# Phone coverage

We compared the deterministic phone changes against PR #46 at `8ad03bd`.
Each stable profile processed the same 2,648 synthetic documents, including
345 phone annotations. Counts overlap across profiles.

## Phone detection and redaction

All four profiles returned the same phone counts. Strict matching requires
the right label and both source byte offsets. Full coverage requires the
redactor to replace every source byte in the annotation.

| Metric | PR #46 | New rules |
| --- | ---: | ---: |
| Phone predictions | 335 | 425 |
| Exact matches | 237 | 340 |
| Strict precision | 70.75% | 80.00% |
| Strict recall | 68.70% | 98.55% |
| Strict F1 | 69.71% | 88.31% |
| Fully covered | 237 | 340 |
| Partially covered | 13 | 0 |
| Fully exposed | 95 | 5 |
| Uncovered phone bytes | 1,156 | 49 |

The new rules recovered 90 exposed numbers and completed all 13 partial
matches. They did not increase the number of unmatched phone predictions.
Of the remaining 85 unmatched predictions, 82 overlap an annotation and
three fall entirely outside annotations.

Two remaining misses have only six digits. Two lack a direct phone cue,
and one fails the existing check for a group of zeros. We kept those
safeguards because short digit groups and identifiers can share a format.

## Effect on all labels

| Profile | Overall strict precision | Fully covered annotations | Documents with a gap |
| --- | ---: | ---: | ---: |
| Fast | 81.59% → 82.35% | 3,392 → 3,495 | 1,742 → 1,700 |
| Efficient | 69.08% → 69.74% | 5,235 → 5,338 | 1,391 → 1,335 |
| Balanced | 76.52% → 77.06% | 5,469 → 5,572 | 1,275 → 1,217 |
| Accurate | 76.41% → 76.95% | 5,488 → 5,591 | 1,272 → 1,214 |

These columns use the default 14-label request for precision and all
8,933 annotations for coverage. The results for every other entity,
including person and street address, were unchanged.

Phone output changed in 86 documents. We compared the source ranges
replaced by `Obscura.redact/2` on both revisions in each of those documents.
Each profile protected 1,107 additional annotated bytes, lost no previously
protected byte and replaced no additional bytes outside annotations.

The separate [redaction run](../redaction_coverage/README.md) agreed on
per-entity coverage, documents with gaps and replacement bytes across
all 12 combinations of profiles and datasets. Its eight-label precision
control gained 103 exact matches from 90 additional predictions in every
profile. Pooled precision rose from 82.97% to 84.30% for Fast, 64.55% to
65.56% for Efficient, 75.53% to 76.38% for Balanced and 75.36% to 76.21%
for Accurate.

To reproduce the aggregate counts, run both commands in the
[benchmark instructions](README.md#reproduce) on the two revisions.
Checking for lost coverage at specific source positions also requires
comparing the union of replacement ranges in each document.

## Independent privacy check

The [independent check](../independent_privacy/README.md) passed on 512
documents with 4,619 annotations. All 256 operator probes passed. No
previously protected annotated byte became visible against either
historical reference. All four profiles matched PR #46 on full, partial
and exposed span counts and bytes replaced outside annotations. This check
found no independent coverage gain. The development results reflect the
phone formats and cues in the three synthetic selections.

## Latency

We timed end-to-end redaction on Apple Silicon using one caller and the
same 192 documents in each run. Each number below is the median of four
runs per revision, alternating which revision went first. Fast processed
7,680 requests per run, Efficient processed 960 and each GPU profile
processed 192. Balanced and Accurate ran on Emily without fallback.

| Profile | p50 before → after | p95 before → after |
| --- | ---: | ---: |
| Fast | 126 → 117.5 µs | 532.5 → 533.5 µs |
| Efficient | 435.5 → 415 µs | 2,033 → 2,027.5 µs |
| Balanced | 22.05 → 21.00 ms | 31.83 → 29.37 ms |
| Accurate | 45.22 → 45.97 ms | 69.30 → 67.37 ms |

The initial implementation checked phone cues across the entire document.
Fast p95 rose from 536 to 683 µs in that comparison. The final recognizer
first checks for a possible digit run and inspects the context only near
local candidates. Fast p50 fell by 6.7% and p95 stayed within 1 µs of the
baseline in the final comparison. The GPU runs varied more than the
differences between revisions. These timings describe this local workload.

The full model runs started before the scan optimization. The final phone
results matched the benchmark build on all 2,648 development and 512
independent documents. We repeated the byte comparison, operator checks,
privacy holdout and independent check with the optimized code.

To repeat the timing comparison, run
`mix run eval/redaction_coverage/performance.exs PROFILE 1 OUTPUT` for
each stable profile on both revisions using the same offline setup.
