# Hybrid rules and overlapping redactions

On 2,648 synthetic documents with 8,933 annotated spans, `:accurate` fully
covered **1,352 additional spans**. The number of documents containing at
least one gap fell by 334. Strict exact-span precision on a separate, fixed
eight-label request fell by 0.06 percentage points overall. The largest
precision drop was on Nemotron.

## Default redaction

Each pair shows the [original baseline](results.json) followed by the new
result. Coverage counts the union of the final placeholder replacements in
source bytes. A full replacement counts even if it has a different label.

| Profile | Fully covered | Full rate | Partial | Exposed | Documents with gaps | Outside bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `:fast` | 3,141 → 3,141 | 35.16% → 35.16% | 181 → 179 | 5,611 → 5,613 | 1,783 → 1,783 | 591 → 583 |
| `:efficient` | 4,980 → 4,998 | 55.75% → 55.95% | 431 → 421 | 3,522 → 3,514 | 1,444 → 1,438 | 2,170 → 2,177 |
| `:balanced` | 3,844 → 5,220 | 43.03% → 58.44% | 401 → 353 | 4,688 → 3,360 | 1,664 → 1,330 | 2,223 → 2,579 |
| `:accurate` | 3,887 → 5,239 | 43.51% → 58.65% | 414 → 363 | 4,632 → 3,331 | 1,661 → 1,327 | 2,223 → 2,579 |

Both TNER profiles now use the six extended deterministic rules. Model
routing, thresholds and assets stayed fixed. Overlap handling applies to
groups of replacements and deletions across all profiles. This explains
the smaller gain for `:efficient`, which already had the rules.

Street addresses accounted for 649 of the additional fully covered
`:accurate` spans and dates for 422. Address labels can represent individual
components. Accurate removed 16,608 more bytes inside annotations and 356
more outside them. Missing annotations can make legitimate removals appear
excessive. In a paired replay of the pinned model outputs on all documents,
both hybrids preserved every byte replaced by the original baseline.

### Overlap regression checks

Compared with `eadcb37`, the fixes preserved every fully covered annotation
in all four profiles. The title rule previously treated the first word
of an organization on the next line as part of the person's name. Excluding
that word moved two organization spans from partial to exposed in
each of `:fast` and `:efficient`, and one in each hybrid. No other span
changed coverage category.

The follow-up fixes for wrapped names, operator precedence and vault
routing after `7eaebde`, `029f6b0`, `21491de`, `af5e413`, `46ac987`, `9712dbd`
and `81b97c2` preserved the coverage category of every annotation and
the exact-span precision of all four profiles.

The benchmark uses default placeholders. Separate regression tests check
wrapped surnames, email boundaries, masks, and the values stored in the
vault. In live checks on both hybrids, restoring an address token recovered
the address while omitting the SSN, phone number, email or card number
marked for deletion. We also checked those four identifier types under
hashing, replacement and masking. Across both hybrids and three conflict
policies, all 72 checks kept the original identifier out of the address
token and the restored text.

We repeated the vault check on all four profiles with the built-in
fallback and a caller-supplied default placeholder. All 96 combinations
kept the nested identifier out of the vault. We also verified that four
dotted email addresses round-tripped intact on all four profiles under
each of three defaults (`mask`, `hash` and `replace`).

We then assigned each identifier its own vault and used a second vault
or a partial mask for the enclosing address. All 192 combinations across
four profiles, four identifiers, two address operators, two ways to
configure them and three conflict policies kept the identifier in its
assigned vault and hid its suffix. In 24 address checks, Denver and
London yielded distinct tokens that restored the complete address.

With the identifier vault configured as the default, 96 more checks
covered enclosing address tokens and partial masks. Another 96 checked
callbacks on either the identifier or the address. In 144 checks across
all four profiles, a separately labeled location stayed out of the
address vault under default replacement, masking and hashing.

The two live hybrid profiles also passed 336 checks on 14 examples
with three conflict policies, two address operators and both string
and structured inputs. SSN, phone and email callbacks received the
complete identifier exactly once. Wrapped contact names and locations
in nearby prose stayed out of visible mask suffixes and address tokens.

The new overlap resolver preserved every annotation's coverage category
and all four profiles' exact-span precision compared with `5d19cea`.
The [operator privacy benchmark](../operator_privacy/README.md) improved
from 921 to 960 passing cases out of 960 across the four profiles, and
from 81 to 96 out of 96 with supplied spans.

Compared with `2d4aec3`, the postal fixes preserved all four profiles'
coverage categories and exact-span precision. The expanded operator
benchmark kept all 1,056 original checks passing. On the 72 generated
address formats, the four profiles passed 1,440 of 1,440 checks, up
from 331 using the same checks on `2d4aec3`.

The follow-up fixes for postal punctuation, wrapped city labels and
conflict policies preserved the coverage category of all 8,933 annotations
per profile and the eight-label precision results compared with `fd6c221`.
The version 3 operator benchmark improved from 2,508 to 2,708 passing
cases out of 2,708. All 2,496 earlier cases continued to pass.

Compared with `51da173`, the wrapped-field fixes preserved every annotation's
coverage category across all four profiles and the fixed eight-label
precision results. Version 4 of the [operator benchmark](../operator_privacy/README.md#fields-on-a-wrapped-address-line)
improved from 2,824 to 3,060 passing cases out of 3,060. The new cases
check postal and contact fields on the continuation line, including names
that could previously be recovered with only the address vault.

Compared with `e842635`, the bounded postal parser and coverage-only
spans preserved the coverage category of all 8,933 annotations per
profile, the eight-label precision results and all 3,060 operator checks.
The independent [privacy holdout](../privacy_holdout/README.md) improved
from 668 to 768 passing checks out of 768. The same synthetic records
passed 47 checks on main at `0d32408`. This check requires complete address
coverage, including formatting, as well as safe handling of adjacent fields.

Compared with `9121378`, the postal boundary fixes kept all 35,732
profile and annotation pairs in the same coverage category. Exact-span
precision stayed unchanged on every profile. The expanded
[operator benchmark](../operator_privacy/README.md#address-layouts-and-location-readers)
improved from 3,080 to 3,224 passing cases out of 3,224. The expanded
[privacy holdout](../privacy_holdout/README.md#version-2-results)
improved from 840 to 1,408 passing cases out of 1,408. Both comparisons
use the same expanded checks on the two builds.

The subsequent fixes to public analysis results, mixed locations and
wrapped postal fields preserved all 35,732 coverage classifications
and exact-span precision on each dataset relative to `4e427af`. All
3,224 operator checks and 1,408 holdout checks still passed. The original
[differential check](../privacy_differential/README.md) detected lost
protection in 1,013 of 2,048 records on `4e427af` compared with main
at `0d32408`. The corrected build lost protection in zero records and
passed the separate callback checks.

Separating postal coverage from field classification preserved all
35,732 coverage classifications relative to `cc6b698`. The
[version 2 differential check](../privacy_differential/README.md#version-2-comparison)
adds compact units, CR-only fields, credentials and international
postal codes under different entity selections. Lost coverage fell from
1,961 cases to zero out of 6,144. All 512 explicit location selections
on credential records kept the code out of the location callback.

The field isolation changes preserved all 35,732 coverage classifications
and exact-span precision relative to `6823c0e`. The
[version 3 differential check](../privacy_differential/README.md#version-3-comparison)
also exercises wrapped units, international localities and adjacent fields
in legacy templates. Cases with lost protection fell from 2,048 to zero
out of 12,288. All 3,328 callback cases passed across three workflows.

The [version 4 differential check](../privacy_differential/README.md#version-4-comparison)
adds trailing blank lines, intermediate building lines, street and city
separators, and adjacent credentials. Against the pinned main revision,
cases with lost protection fell from 2,435 on `6f39362` to zero out of
18,432. All 6,400 callback cases passed for direct, structured, staged and
batch workflows. The paired check also preserved all 35,732 coverage
classifications and exact-span precision relative to `6f39362`.

The [version 5 differential check](../privacy_differential/README.md#version-5-comparison)
covers comma-separated access codes, names and units before a standalone
postcode, wrapped credentials, ambiguous locality labels and CR-only
addresses. Relative to main, lost coverage fell from 2,048 cases on
`5ae4c51` to zero out of 24,576. All 11,008 callback checks passed across
the four workflows. The paired comparison with `5ae4c51` found identical
coverage classifications for all 35,732 profile and span combinations,
with unchanged exact-span precision.

### Simplified overlap resolution

Compared with `c7061ec`, collecting required bytes before conflict
resolution preserved all 35,732 coverage classifications. The four
profiles retained their strict precision on the eight-label request.
The operator matrix passed 3,224 checks and the generated holdout
passed 1,408. The differential run found zero coverage losses in
24,576 cases and passed all 11,008 callback checks.

In a separate replay with the default entity scope, one generated
address with a spelled-out country stayed fully covered but lost its
exact street match. The stricter grammar limits the text a street
operator can read. For `:accurate`, exact matches went from 4,520/5,980
to 4,519/5,981 (75.59% to 75.56%). For `:balanced`, they went from
4,501/5,946 to 4,500/5,947 (75.70% to 75.67%). The
[independent evaluation](../independent_privacy/README.md) uses a
separate sample and a byte-level release criterion.

## Exact-span precision

A separate pass called `Obscura.analyze/2` with the same eight requested
entities before and after. The gold set had 4,320 annotations. Strict precision
is the number of exact entity and byte matches divided by all predictions.
Compatibility precision uses `Obscura.Eval.Metrics`, which keeps wrong entity
types and offset mismatches separate from its false-positive denominator.
All pooled figures divide summed counts.

| Profile | Exact matches / predictions before | After | Strict precision | Compatibility precision |
| --- | ---: | ---: | ---: | ---: |
| `:fast` | 1,688 / 2,050 | 1,689 / 2,050 | 82.34% → 82.39% | 90.61% → 90.61% |
| `:efficient` | 2,811 / 4,373 | 2,811 / 4,370 | 64.28% → 64.32% | 74.64% → 74.70% |
| `:balanced` | 2,844 / 3,783 | 3,018 / 4,010 | 75.18% → 75.26% | 84.12% → 83.95% |
| `:accurate` | 2,887 / 3,841 | 3,037 / 4,044 | 75.16% → 75.10% | 83.97% → 83.71% |

| Selection | Balanced full | Balanced strict precision | Accurate full | Accurate strict precision |
| --- | ---: | ---: | ---: | ---: |
| Generated holdout | 795 → 1,363 | 77.68% → 78.48% | 820 → 1,370 | 77.94% → 78.33% |
| Synth V2 | 1,573 → 2,015 | 79.35% → 79.55% | 1,588 → 2,024 | 79.01% → 79.14% |
| Nemotron | 1,476 → 1,842 | 67.95% → 66.88% | 1,479 → 1,845 | 68.03% → 66.96% |

The Nemotron gains largely came from dates, which the eight-label request
excludes. In a replay of that request, 16 of 21 new `:accurate` predictions
came from the `:by_person` rule. None of the 21 exactly matched an annotation.
Of the 16 matches after “by”, 14 overlapped a company name, one covered
separate first and last name labels, and one overlapped no annotation.
The shared request excludes organizations. The [byline follow-up](by-person.md)
reports the effect of separating company matches from person matches.

As a secondary check, replaying each hybrid's default analyzer scope gave
strict precision of 71.00% → 75.56% for `:accurate` and 70.96% → 75.67%
for `:balanced`. Those requests added three entity types, so the prediction
mix changed. The fixed eight-label comparison isolates the shared scope.

## Reproduction and limits

The baseline is the code at `0d32408` with the original coverage results
from `6ffa073`. The intervening benchmark PR only added evaluation code,
tests and documentation. Precision was measured again on the baseline and
the updated code. Use the [same frozen inputs and cached assets](README.md#reproduce)
on both revisions. The updated benchmark runner can also be used on the
baseline by copying only `eval/redaction_coverage/run.exs` and
`tooling/obscura/eval/redaction_coverage.ex` into that checkout. Put the
latter under `lib/obscura/eval/` on the older baseline.

```sh
MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise \
  mix run eval/redaction_coverage/run.exs --with-precision
```

The tables use one live pass per measurement. Model runs used Emily on GPU
without fallback. The paired checks reused saved model predictions and
matched live aggregate counts. These development results do not replace
the [promoted benchmarks](../authoritative/README.md). The same synthetic
selections informed the change and cannot establish production performance.
