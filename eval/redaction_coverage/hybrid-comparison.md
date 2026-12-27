# Hybrid rules and overlapping redactions

On 2,648 synthetic documents with 8,933 annotated spans, `:accurate` fully
covered **1,352 additional spans**. The number of documents containing at
least one gap fell by 334. Strict exact-span precision on a separate, fixed
eight-label request fell by 0.09 percentage points overall. The largest
precision drop was on Nemotron.

## Default redaction

Each pair shows the [original baseline](results.json) followed by the new
result. Coverage counts the union of the final placeholder replacements in
source bytes. A full replacement counts even if it has a different label.

| Profile | Fully covered | Full rate | Partial | Exposed | Documents with gaps | Outside bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `:fast` | 3,141 → 3,141 | 35.16% → 35.16% | 181 → 181 | 5,611 → 5,611 | 1,783 → 1,783 | 591 → 591 |
| `:efficient` | 4,980 → 4,998 | 55.75% → 55.95% | 431 → 423 | 3,522 → 3,512 | 1,444 → 1,438 | 2,170 → 2,185 |
| `:balanced` | 3,844 → 5,220 | 43.03% → 58.44% | 401 → 354 | 4,688 → 3,359 | 1,664 → 1,330 | 2,223 → 2,587 |
| `:accurate` | 3,887 → 5,239 | 43.51% → 58.65% | 414 → 364 | 4,632 → 3,330 | 1,661 → 1,327 | 2,223 → 2,587 |

Both TNER profiles now use the six extended deterministic rules. Model
routing, thresholds and assets stayed fixed. Overlap handling applies to
replacement-only redaction across all profiles. This explains the smaller
change for `:efficient`, which already had the rules.

Street addresses accounted for 649 of the additional fully covered
`:accurate` spans and dates for 422. Address labels can represent individual
components. Accurate removed 16,613 more bytes inside annotations and 364
more outside them. Missing annotations can make legitimate removals appear
excessive. In a paired replay of the pinned model outputs on all documents,
both hybrids preserved every previously replaced byte.

## Exact-span precision

A separate pass called `Obscura.analyze/2` with the same eight requested
entities before and after. The gold set had 4,320 annotations. Strict precision
is the number of exact entity and byte matches divided by all predictions.
Compatibility precision uses `Obscura.Eval.Metrics`, which keeps wrong entity
types and offset mismatches separate from its false-positive denominator.
All pooled figures divide summed counts.

| Profile | Exact matches / predictions before | After | Strict precision | Compatibility precision |
| --- | ---: | ---: | ---: | ---: |
| `:fast` | 1,688 / 2,050 | 1,688 / 2,050 | 82.34% → 82.34% | 90.61% → 90.61% |
| `:efficient` | 2,811 / 4,373 | 2,811 / 4,373 | 64.28% → 64.28% | 74.64% → 74.64% |
| `:balanced` | 2,844 / 3,783 | 3,017 / 4,010 | 75.18% → 75.24% | 84.12% → 83.95% |
| `:accurate` | 2,887 / 3,841 | 3,036 / 4,044 | 75.16% → 75.07% | 83.97% → 83.71% |

| Selection | Balanced full | Balanced strict precision | Accurate full | Accurate strict precision |
| --- | ---: | ---: | ---: | ---: |
| Generated holdout | 795 → 1,363 | 77.68% → 78.48% | 820 → 1,370 | 77.94% → 78.33% |
| Synth V2 | 1,573 → 2,015 | 79.35% → 79.55% | 1,588 → 2,024 | 79.01% → 79.14% |
| Nemotron | 1,476 → 1,842 | 67.95% → 66.80% | 1,479 → 1,845 | 68.03% → 66.88% |

The Nemotron gains largely came from dates, which the eight-label request
excludes. In a replay of that request, 16 of 22 new `:accurate` predictions
came from the `:by_person` rule. None of the 22 exactly matched an annotation.
Of the 16 matches after “by”, 14 overlapped a company name, one covered
separate first and last name labels, and one overlapped no annotation.
The shared request excludes organizations. Review this rule on independent
data with both people and organizations before tuning it.

As a secondary check, replaying each hybrid's default analyzer scope gave
strict precision of 71.00% → 75.57% for `:accurate` and 70.96% → 75.68%
for `:balanced`. Those requests added three entity types, so the prediction
mix changed. The fixed eight-label comparison isolates the shared scope.

## Reproduction and limits

The baseline is the code at `0d32408` with the original coverage results
from `6ffa073`. The intervening benchmark PR only added evaluation code,
tests and documentation. Precision was measured again on the baseline and
the updated code. Use the [same frozen inputs and cached assets](README.md#reproduce)
on both revisions. The updated benchmark runner can also be used on the
baseline by copying only `eval/redaction_coverage/run.exs` and
`lib/obscura/eval/redaction_coverage.ex` into that checkout.

```sh
MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise \
  mix run eval/redaction_coverage/run.exs --with-precision
```

The tables use one live pass per measurement. Model runs used Emily on GPU
without fallback. The paired checks reused saved model predictions and
matched live aggregate counts. These development results do not replace
the [promoted benchmarks](../authoritative/README.md). The same synthetic
selections informed the change and cannot establish production performance.
