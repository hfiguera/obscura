# Street address coverage

We compared the shared postal component rules with [PR #45](README.md)
at `3d3302a`. Each stable profile processed 2,648 synthetic documents from
the same three frozen selections. Each arrow runs from the baseline to
the new rules. The profiles see the same documents, so counts across
profiles overlap.

## Address annotations

The samples contain 1,456 street address annotations. An annotation can
represent a single building number, street or unit, or an entire postal
block. Full coverage means every source byte in that annotation was
replaced, regardless of which label caused the replacement.

| Profile | Fully covered | Partial | Exposed | Uncovered address span bytes |
| --- | ---: | ---: | ---: | ---: |
| Fast | 649 → 896 | 24 → 40 | 783 → 520 | 16,997 → 13,472 |
| Efficient | 684 → 919 | 231 → 192 | 541 → 345 | 13,373 → 10,677 |
| Balanced | 653 → 900 | 165 → 171 | 638 → 385 | 14,724 → 11,247 |
| Accurate | 653 → 900 | 174 → 179 | 629 → 377 | 14,647 → 11,170 |

## Detection accuracy

Strict precision requires an exact label and byte range. The address
columns use only `:street_address` predictions. Overall precision uses
all predictions from the default 14-label request.

| Profile | Exact addresses | Predicted addresses | Address precision | Overall precision |
| --- | ---: | ---: | ---: | ---: |
| Fast | 644 → 890 | 684 → 954 | 94.15% → 93.29% | 80.86% → 81.59% |
| Efficient | 644 → 890 | 684 → 954 | 94.15% → 93.29% | 68.06% → 69.08% |
| Balanced | 644 → 890 | 684 → 954 | 94.15% → 93.29% | 75.86% → 76.52% |
| Accurate | 644 → 890 | 684 → 954 | 94.15% → 93.29% | 75.74% → 76.41% |

Exact address recall rose from 44.23% to 61.13% in each profile. Of 270
additional address predictions, 246 matched the label and offsets exactly.
Boundary mismatches rose from 15 to 33. Another six predictions overlapped
annotations but remained unpaired after one-to-one matching. No new street
address prediction fell entirely outside the annotations. Address precision
declined by 0.86 percentage points while address F1 rose from 60.19% to
73.86%. Some datasets annotate an entire address as a single span, while
these rules can return separate components.

## Redaction across all labels

This table includes all 8,933 annotations, including 1,555 outside the
default scope. We compared the union of replaced source byte positions
within annotations for each document before and after the change.

| Profile | Fully covered spans | Documents with a gap | Additional unique bytes protected | Replaced bytes outside annotations |
| --- | ---: | ---: | ---: | ---: |
| Fast | 3,143 → 3,392 | 1,781 → 1,742 | 3,535 | 583 → 590 |
| Efficient | 4,998 → 5,235 | 1,438 → 1,391 | 2,706 | 2,176 → 2,183 |
| Balanced | 5,220 → 5,469 | 1,330 → 1,275 | 3,487 | 2,579 → 2,586 |
| Accurate | 5,239 → 5,488 | 1,327 → 1,272 | 3,487 | 2,579 → 2,586 |

No previously protected annotated byte became visible in any of the
four profiles. Fast gained coverage in 169 documents, Efficient in 160,
and Balanced and Accurate in 169 each. Each profile replaced seven more
bytes outside annotations in one document, where the street suffix
extended beyond the annotated span. Exact person matches and coverage
counts for people were unchanged.

The separate eight-label precision control reproduced the baseline
exact matches and prediction counts in every profile. Fast scored
1,691/2,038, Efficient 2,812/4,356, Balanced 3,018/3,996 and Accurate
3,037/4,030. All 12 profile and dataset combinations matched the
independent redaction run for per-entity coverage and replacement bytes.

## Fast latency

We ran `mix run eval/redaction_coverage/performance.exs fast 1 OUTPUT`
four times per revision, alternating which revision went first. Each run
used one caller and 7,680 requests over the same 192 documents on Apple
Silicon. The median of the four p50 values rose from 119.5 to 123.5 µs.
The median p95 rose from 452 to 522.5 µs. The extra recognition and
replacement work had a larger cost on slower requests. These timings
describe the local Fast workload only.

## Independent checks

On the [independent corpus](../independent_privacy/README.md), all 256
operator probes passed. No previously protected annotated bytes became
visible against either historical reference. Among 4,619 annotations in
512 documents, Fast moved 11 from exposed to partial coverage, Balanced
and Accurate moved three each, and Efficient's counts stayed unchanged.
No profile gained a fully covered annotation. Replacement outside labels
rose by 40 bytes for Fast, 14 for Efficient and 19 each for Balanced and
Accurate out of 299,272 input bytes. The larger gains on the development
datasets depend on the address formats and annotation conventions.

To reproduce the coverage and precision tables, run both commands in the
[benchmark instructions](README.md#reproduce) on the two revisions.
The position-by-position check also needs the source replacement ranges
from `Obscura.redact/2` on each revision. Aggregate reports alone cannot
establish whether a newly protected byte compensates for a different byte
becoming visible.
