# Obscura 0.5.4 release review

For historical replays, run the instructions from the corresponding release
tag. Releases 0.5.1 through 0.5.4 pinned the same versions of the
[person-name](rc051/frozen/person_names.exs.txt) and
[redaction](rc051/frozen/redaction_performance.exs.txt) benchmarks.
The verifier checks those snapshots against the original release hashes.
The current benchmark scripts use EMLX.

The [package snapshot](rc054/verification.json) (`9ad6385`) reproduced
v0.5.3 (`f48c731`) on 7,648 documents and 320 controls per profile.
Fast, Efficient, Balanced and Accurate returned identical default entity
types, UTF-8 byte offsets and replacement ranges across versions. Omitting
the profile matched Fast. This replay measures changes on known inputs.
It cannot establish detection quality on unseen data.

## Custom rules and tokenization

With the offline models, a rule requiring an employee ID label selected
only the digits of the labeled ID. The prefix and the adjacent order
number stayed visible. Named and numbered groups agreed on all four
profiles. The vault stored just the digits and restored the original
text. See the [upgrade notes](../../RELEASE_NOTES.md#updating-from-053)
for existing pattern maps and optional groups.

An additional [tokenizer check](rc054/tokens.exs) compared 176 inputs
for each of seven encodings. Token IDs and character offsets matched
0.5.3, and all 1,232 byte and text round trips succeeded.

## Privacy and operators

Each profile passed 779 operator cases and 352 privacy holdouts. The
Fast differential found no regressions in 24,576 cases. All 11,008
callback isolation checks and 108 supplied cases passed.

The existing Efficient advisory remains. Of 688 synthetic cases, 117
differed from Fast expectations, including 104 with additional values.
Both Efficient builds produced identical traces. No callback received
bytes outside the selected match, but a model match can include more
text than a deterministic rule. Check model boundaries before giving
custom operators access to sensitive values.

## Installation and test environment

The minimum and current consumers installed the same archive on Elixir
1.17.3 and 1.20.5. Each passed production compilation, the CLI, seven
doctests, three consumer tests and the regional phone checks. The base
suite passed 1,462 checks and the offline integration suites passed 11.
The compatibility and optional suites passed across Elixir 1.17–1.20.

Some short timeout assertions failed locally while multiple suites and
model replays shared the machine. The affected suites passed separately.
Both failed 1.18 seeds (704362 and 813368) also passed in full once the
model runs ended. No assertions or timeouts changed.

See the [protocol](rc054/PROTOCOL.md), [replay steps](rc054/REPRODUCE.md),
[aggregate results](rc054/results.json) and [release record](v0.5.4.json).

## Latency

On the 192-document panel the median of two p95 measurements changed
by −1.20% for Fast, +0.77% for Efficient, −21.84% for Balanced and
−2.38% for Accurate. No increase crossed the 10% repeat threshold.
These results describe this machine and sample only. Two pairs do
not establish a general speedup.

# Obscura 0.5.3 release review

**Eligible with one existing advisory.** The tested archive passed the
[release gate](../../docs/release-governance.md#verification).

The change in this patch concerns calls that supply their own recognizers.
With default options, all four profiles returned the same entity types,
UTF-8 byte offsets and replacement ranges as v0.5.2. We checked 7,648
documents and 320 controls per profile. Omitting the profile matched Fast.
These results describe a replay of known inputs. They do not establish
accuracy on new data.

## Custom rules and compatibility

We compared v0.5.2 (`2d0d661`) with the [package snapshot](rc053/verification.json)
(`f2df656`). With offline models, all four profiles recognized an account
alongside the requested detectors and kept Friday visible. A custom
extension rule also redacted a phone extension. Single and batch results
agreed, invalid recognizers returned errors, and turning off built-ins
suppressed the automatic phone rule.

The documented API, default profile and dependencies are unchanged.
The patch restores the requested recognizers for supported calls. Callers
that relied on ignored options or omitted model resources should review
the [upgrade notes](../../RELEASE_NOTES.md#updating-from-052). Underlying
serving options remain experimental.

## Privacy and operators

Each profile passed 779 operator cases and 352 synthetic privacy holdouts.
The Fast differential found zero regressions in 24,576 cases. All 11,008
callback isolation checks and 108 supplied cases passed.

The existing Efficient reader advisory remains. On 688 synthetic cases,
117 differed from Fast expectations, including 104 with additional values.
The two Efficient versions produced identical traces. No callback received
bytes outside the selected match. Review model boundaries before letting
custom operators read sensitive fields.

## Installation

Both clean consumers verified the same archive SHA-256 on Elixir 1.17.3
and 1.20.5. Production compilation, the CLI, seven doctests, two consumer
tests and optional phone checks passed on each. The compatibility and
optional suites ran across Elixir 1.17 through 1.20. See the
[protocol](rc053/PROTOCOL.md), [replay steps](rc053/REPRODUCE.md),
[aggregate results](rc053/results.json) and [release record](v0.5.3.json).

## Latency

On the 192-document panel, the median of two p95 measurements changed
by +0.60% for Fast, −4.69% for Efficient, −1.99% for Balanced and +8.83%
for Accurate. No profile crossed the 10% repeat threshold. Accurate
varied between runs on both builds. These observations are specific to
this hardware and workload.

# Obscura 0.5.2 release review

**Eligible for release with two advisories.** The tested archive passed
the [release gate](../../docs/release-governance.md#verification).
Location F1 and coverage improved, with a small loss in overall precision.
Batch analysis took 8–11% less time per document on inputs borrowed from
large JSON buffers. Pooled single-document redaction stayed within 1.4%
of the previous version.

We compared v0.5.1 (`15c957f`) with the package snapshot `a11058d`. Both
builds used the same selections, locked dependencies, offline assets and
deterministic phone parser. The [patch notes](../../RELEASE_NOTES.md#updating-from-051)
describe the changes to postal detection and input handling.

## Exact detection and coverage

The tables show 0.5.1 → 0.5.2. A single number means the values matched.
All 14 supported types were enabled together. Exact hits require a matching
type and both UTF-8 byte offsets under default conflict resolution. Micro F1
uses 20,417 supported annotations and all predictions. Location F1 uses
the location subset of the same run. Coverage counts all 21,972 annotations,
including unsupported types, and uses actual replacement ranges.

| Dataset | Documents | Fast F1 | Fast location F1 | Efficient F1 | Efficient location F1 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Generated Large | 648 | 68.68% → 69.04% | 69.47% → 70.17% | 72.53% → 72.72% | 71.32% → 71.39% |
| Synth v2 | 1,500 | 63.94% → 63.93% | 53.79% → 53.92% | 67.94% → 67.95% | 60.69% → 60.86% |
| Nemotron | 500 | 54.48% → 55.76% | 0.49% → 16.33% | 62.75% → 62.99% | 70.11% → 71.13% |
| Gretel | 5,000 | 69.66% → 69.32% | 0.11% → 1.35% | 71.11% → 70.95% | 15.09% → 15.45% |
| Pooled | 7,648 | 67.01% → 66.97% | 21.98% → 24.08% | 69.84% → 69.78% | 37.77% → 38.09% |

| Profile | Precision | Recall | Exact | Fully covered | Covered bytes | Outside bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 82.02% → 81.26% | 56.64% → 56.96% | 11,565 → 11,629 | 11,876 → 11,950 | 172,486 → 174,448 | 17,055 → 17,367 |
| Efficient | 68.47% → 68.23% | 71.27% → 71.41% | 14,551 → 14,579 | 15,746 → 15,800 | 241,506 → 242,378 | 30,155 → 30,357 |

| Dataset | Fast extra full labels | Fast extra protected bytes | Fast extra outside | Efficient extra full labels | Efficient extra protected bytes | Efficient extra outside |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Generated Large | 10 | 115 | 0 | 8 | 73 | 2 |
| Synth v2 | 4 | 154 | 0 | 8 | 133 | 0 |
| Nemotron | 40 | 382 | 0 | 18 | 84 | 47 |
| Gretel | 20 | 1,311 | 312 | 20 | 582 | 153 |
| Pooled | 74 | 1,962 | 312 | 54 | 872 | 202 |

Neither profile lost an exact hit or exposed a previously covered
annotated byte. Fast added 137 locations and 74 street addresses. Of those
211 predictions, 64 were exact, 113 otherwise overlapped annotations and
34 fell outside labels. Efficient added 42 locations and 74 street addresses
and dropped one inexact location. Its additions included 28 exact hits,
74 other overlaps and 14 without overlap. Extra bytes outside labels
affected 23 Fast and 41 Efficient documents.

Nemotron showed the largest location F1 gain for Fast. On Gretel many
extra address fragments failed to match exact boundaries. Both profiles
therefore lost a little pooled precision and F1 despite higher recall and
coverage. Unlabeled text can contain sensitive values. The extra bytes
measure potential over-redaction. These selections were studied during
development and give no independent estimate of accuracy on new inputs.

Balanced and Accurate retained their predictions and replacement ranges
on all four datasets. Default requests matched Fast in both versions,
including all 320 name controls. Fast and Efficient each matched all 12
positive postal controls and added no hits on the 12 negative controls.

## Worker latency on all 7,648 documents

Each value is the median of the round means in microseconds per document.
Positive changes mean slower calls. A cold worker handles its first request.
A reused worker handles 60 warm-up documents or two batches first.
Process creation, message delivery and model loading are outside the timer.
The same borrowed input slices reach each library. Callers did no explicit
detachment. Timings describe this host and input layout.

### Single-document redaction

Six alternating paired rounds of `Obscura.redact/2`.

| Dataset | Fast cold | Fast warm | Efficient cold | Efficient warm |
| --- | ---: | ---: | ---: | ---: |
| Generated Large | 87.8 → 87.2 (-0.6%) | 85.5 → 85.4 (-0.1%) | 339.4 → 338.7 (-0.2%) | 335.0 → 332.7 (-0.7%) |
| Synth v2 | 74.8 → 79.5 (+6.2%) | 73.2 → 73.1 (0.0%) | 324.6 → 323.1 (-0.4%) | 321.4 → 321.7 (+0.1%) |
| Nemotron | 358.4 → 369.3 (+3.0%) | 352.5 → 363.0 (+3.0%) | 1650.3 → 1619.4 (-1.9%) | 1627.8 → 1608.5 (-1.2%) |
| Gretel | 158.9 → 155.6 (-2.1%) | 157.3 → 158.7 (+0.9%) | 627.7 → 623.3 (-0.7%) | 615.0 → 621.2 (+1.0%) |
| Pooled | 150.4 → 149.2 (-0.8%) | 148.2 → 150.1 (+1.3%) | 609.8 → 605.6 (-0.7%) | 602.9 → 604.2 (+0.2%) |

The largest single-document increase was Fast on Synth v2 with fresh
workers (+6.2%). Fast also took 3.0% longer on Nemotron in both modes.
Efficient stayed within 2% on each selection.

### Batch analysis

Four alternating paired rounds of `Obscura.analyze_many/2`, up to 32 documents per call.

| Dataset | Fast cold | Fast warm | Efficient cold | Efficient warm |
| --- | ---: | ---: | ---: | ---: |
| Generated Large | 79.3 → 72.8 (-8.3%) | 78.7 → 71.6 (-9.0%) | 345.8 → 303.2 (-12.3%) | 344.2 → 301.6 (-12.4%) |
| Synth v2 | 65.3 → 59.9 (-8.3%) | 64.9 → 59.5 (-8.3%) | 330.8 → 291.6 (-11.9%) | 329.3 → 287.2 (-12.8%) |
| Nemotron | 346.0 → 324.6 (-6.2%) | 346.2 → 322.7 (-6.8%) | 1714.4 → 1565.4 (-8.7%) | 1782.6 → 1555.2 (-12.8%) |
| Gretel | 149.7 → 135.5 (-9.5%) | 147.5 → 135.0 (-8.4%) | 649.7 → 572.7 (-11.8%) | 642.0 → 577.1 (-10.1%) |
| Pooled | 139.9 → 127.9 (-8.6%) | 138.4 → 127.2 (-8.1%) | 631.0 → 560.9 (-11.1%) | 632.8 → 561.2 (-11.3%) |

All four datasets improved in both modes. The batch API can release a
large backing buffer by copying small borrowed slices. Independently
allocated strings may see less benefit.

Separate verification replays matched cold and warm outputs within each
build and reproduced the [reviewed postal hashes](../postal_location/detach/results.json).
The [worker results](rc052/worker-results.json) retain round means and
per-call p50 and p95. Batch percentiles describe whole calls.

## Standard release latency check

The established 192-document warm redaction panel uses one caller, six
schedulers and two opposite-order pairs. Times are median p95 in
milliseconds. The [release results](rc052/results.json) include p50 and
the four independent 64-document latency samples.

| Profile | 0.5.1 | 0.5.2 | Change | Repeat change |
| --- | ---: | ---: | ---: | ---: |
| Fast | 0.4725 | 0.4845 | +2.54% | — |
| Efficient | 2.0740 | 1.8715 | -9.76% | — |
| Balanced | 18.3375 | 18.3305 | -0.04% | — |
| Accurate | 46.9110 | 38.8140 | -17.26% | — |

No profile crossed the 10% increase threshold for a repeat. The Efficient
and Accurate baselines varied substantially between orders. For example,
Accurate p95 ranged from 39.27 to 54.55 ms on 0.5.1. These two pairs
cannot establish a repeatable speedup.

## Release checks

- All four profiles passed 779 operator cases and 352 privacy holdouts
  each. All 108 supplied cases passed. Fast passed 24,576 differential
  cases and 11,008 callback isolation checks.
- Both versions produced identical Efficient callback traces across the
  four reader workflows. Of 688 synthetic cases, 117 differed from Fast's
  expected strings and 104 contained extra values. Those values matched
  Efficient spans of the configured type. For example, a model location
  can include a street, and a person can include a title. Applications
  should treat custom readers as trusted recipients of the entire match.
- The base suite passed 1,351 checks with 25 exclusions. The real spaCy
  suite passed six checks. Compatibility and optional suites covered Elixir
  1.17.3 through 1.20.5 across OTP 27–29. A 40 ms inactivity test timed out
  during concurrent validation and passed six isolated attempts and the
  unchanged full rerun.
- Clean consumers on minimum and current Elixir installed the same Hex
  archive. Both passed production compilation, CLI, offline Efficient,
  doctests and optional hybrid phone checks. The unpacked package passed
  on minimum Elixir. Strict option errors and eight valid migration outputs
  matched 0.5.1.

See the [protocol](rc052/PROTOCOL.md), [reproduction steps](rc052/REPRODUCE.md),
[verification](rc052/verification.json) and [decision](v0.5.2.json).

# Obscura 0.5.1 release review

**Eligible for release with two advisories.** The archive passed the
[release gate](../../docs/release-governance.md#verification). Fast and
Efficient improved exact detection and warm latency. No profile lost an
exact match or exposed a previously covered annotated byte.

We compared tag `v0.5.0` (`c1ce104`) with the 0.5.1 package snapshot
`a154a82`. The two builds used identical dependencies, assets and selections.
Each profile ran with its default phone parser. The additional hybrid parser
is opt-in. The [patch notes](../../RELEASE_NOTES.md#updating-from-050) explain
how longer matches can affect custom replacements and stored offsets.

## Detection across four datasets

The tables show 0.5.0 → 0.5.1. A single number means the results matched.
The first table scores exact typed byte spans for all 14 supported entities.
It counts every prediction and 20,417 supported annotations. Pooled micro F1
uses total counts across all 7,648 documents.

| Dataset | Documents | Fast | Efficient | Balanced | Accurate |
| --- | ---: | ---: | ---: | ---: | ---: |
| Generated Large | 648 | 68.68% | 72.53% | 78.36% | 78.51% |
| Synth v2 | 1,500 | 63.94% | 67.94% | 78.12% | 78.16% |
| Nemotron | 500 | 54.48% | 62.75% | 67.50% | 67.58% |
| Gretel | 5,000 | 67.75% → 69.66% | 69.55% → 71.11% | 71.52% | 71.50% |
| Pooled | 7,648 | 65.72% → 67.01% | 68.79% → 69.84% | 72.49% | 72.51% |

The release check below also counts 1,555 annotations outside the supported
set, for a total of 21,972 annotations. Full coverage measures whether
replacements hide every byte of a label, regardless of predicted type.

| Profile | Exact matches | All-label F1 | Fully covered labels | Covered bytes | Bytes outside labels |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 11,254 → 11,565 | 62.87% → 64.12% | 11,569 → 11,876 | 168,953 → 172,486 | 17,046 → 17,055 |
| Efficient | 14,240 → 14,551 | 66.30% → 67.33% | 15,439 → 15,746 | 237,978 → 241,506 | 30,146 → 30,155 |
| Balanced | 14,731 | 69.82% | 15,521 | 233,155 | 27,494 |
| Accurate | 14,751 | 69.84% | 15,541 | 233,394 | 27,510 |

Fast and Efficient each gained 166 exact phone matches and 145 exact
US SSN matches on 304 Gretel documents. Each fully covered 307 more labels.
The other datasets and 320 additional name controls were unchanged for all
profiles. Balanced and Accurate also preserved every prediction and
replacement range on Gretel. Omitting the profile matched Fast on both versions.

**Advisory.** Both Fast and Efficient also masked the same nine digits on
one Gretel document after an explicit SSN cue. No annotation overlapped
that number. The scorer counts this as a false positive. The reference
cannot establish whether the value was sensitive. Review similar numeric
fields when deploying custom replacements. These replays use previously
studied inputs and cannot establish accuracy on unseen data.

## Warm redaction latency

Values are milliseconds on an Apple M4 Max with one caller, six schedulers
and two pairs in opposite orders. These are medians of run percentiles.
The standard 192-document workload drives the release alert. Efficient
used the native spaCy CPU worker. Balanced and Accurate used Emily on the GPU
with fallback disabled.

| Profile | p50 | p95 | p95 change |
| --- | ---: | ---: | ---: |
| Fast | 0.1090 → 0.0745 | 0.6355 → 0.5055 | -20.46% |
| Efficient | 0.3810 → 0.3270 | 2.0270 → 1.9405 | -4.27% |
| Balanced | 20.3430 → 18.5680 | 24.0595 → 20.6810 | -14.04% |
| Accurate | 38.9485 → 37.6525 | 51.3125 → 52.9105 | +3.11% |

The separate samples below show warm p95 in milliseconds on 64
length-stratified documents per dataset. Small samples can amplify
timing variation. The [results](rc051/results.json) include both runs
and per-dataset p50 values.

| Dataset | Fast | Efficient | Balanced | Accurate |
| --- | ---: | ---: | ---: | ---: |
| Generated Large | 0.1685 → 0.1375 | 0.6250 → 0.5675 | 21.1420 → 21.4930 | 46.3250 → 45.2760 |
| Synth v2 | 0.1535 → 0.1115 | 0.6490 → 0.5730 | 21.1080 → 21.0205 | 46.7020 → 52.1515 |
| Nemotron | 1.0710 → 0.8280 | 3.9960 → 3.7495 | 21.2680 → 20.0995 | 59.7395 → 49.1800 |
| Gretel | 0.4065 → 0.3280 | 1.1220 → 1.0425 | 21.6165 → 20.4960 | 50.7660 → 50.8945 |

Fast and Efficient improved p95 on all four samples. GPU latency varied
more. Balanced's baseline p95 ranged from 20.621 to 27.498 ms on the
standard workload, so its measured reduction may overstate the gain.
The initial 192-document comparison stayed below the 10% growth threshold.

**Accurate latency advisory.** The 11.67% increase on the Synth v2
sample prompted an additional comparison. On that run the standard
workload crossed the 10% threshold, so we repeated it. Each row uses
two opposite-order pairs. All three comparisons remain in the evidence.

| Accurate run | Standard p95 (ms) | Change | Synth v2 p95 change |
| --- | ---: | ---: | ---: |
| Initial | 51.3125 → 52.9105 | +3.11% | +11.67% |
| Follow-up | 64.3530 → 78.3505 | +21.75% | −2.23% |
| Repeat | 39.3555 → 37.6725 | −4.28% | −4.89% |

The 15% alert did not recur. Baseline p95 ranged from 37.272 to 90.851 ms
across the six runs. Background CPU load was high after the follow-up and
fell during the repeat. The direction of Accurate's latency change remains
uncertain. Recheck on an idle host before making a performance claim.

## Release validation

- Elixir 1.20.5 on OTP 29.2.1 passed 1,333 base checks and six real spaCy
  tests. Compatibility checks passed on 1.17.3, 1.18.4 and 1.19.5. The
  optional suite passed on all four runtimes.
- The differential suite found zero regressions in 24,576 cases. All
  11,008 callback isolation cases and 108 supplied cases passed. Each
  profile passed 779 operator checks and 352 privacy holdouts.
- Both releases rejected unknown and duplicate options, applied the valid
  field policy and returned identical text for eight valid calls.
- The unpacked archive passed on the minimum runtime. Clean consumers on
  1.17.3 and 1.20.5 installed the same archive from a local Hex registry,
  compiled in production mode, exercised the CLI and offline Efficient,
  and passed seven doctests and two tests each. Separate consumers with
  `ex_phone_number` installed verified opt-in regional detection on both
  runtimes with Fast and Efficient.
- The [protocol](rc051/PROTOCOL.md), [results](rc051/results.json),
  [verification record](rc051/verification.json), [replay instructions](rc051/REPRODUCE.md)
  and [decision](v0.5.1.json) identify the comparison, findings and tested
  archive. Verify the archive checksum again before publishing.

---

# Obscura 0.5.0 release review

**Eligible for release.** The [release gate](../../docs/release-governance.md#verification)
verified the archive installed by both clean consumers. All required checks
passed. No timing or privacy regression crossed a review threshold.

## Upgrading from 0.4.0

This minor release intentionally changes how public entry points handle
unknown and duplicate options. The [migration replay](rc050/migration.exs)
confirmed that 0.4.0 silently left the synthetic field intact with
`field_policy:`. Version 0.5.0 returns `:unknown_option`. Duplicate keys
now return `:duplicate_option`. The correct `field_policies:` call dropped
the field on both versions. All eight valid text outputs matched.

The [upgrade checklist](../../RELEASE_NOTES.md#upgrade-checklist) covers
both option handling and moving seven experimental commands to a checkout.
The [API contract](../../docs/public-api-stability.md) and package tests
cover the 0.5.x runtime surface. Fast remains the default.

## Paired results

Each version processed 648 generated holdouts, 1,500 Synth v2 documents
and 500 Nemotron documents. All four profiles preserved predicted spans,
entity types and replacement ranges on every document and on 320 additional
name controls. Omitting the profile matched Fast on all 2,648 documents.

| Profile | Exact matches | Micro F1 | Fully covered spans | Covered bytes | Replaced bytes outside annotations |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 3,560 | 54.40% | 3,797 | 56,919 | 520 |
| Efficient | 4,646 | 60.47% | 5,595 | 75,596 | 2,109 |
| Balanced | 5,169 | 66.88% | 5,824 | 79,825 | 2,512 |
| Accurate | 5,188 | 66.98% | 5,843 | 80,038 | 2,512 |

These figures apply to both versions. The replay counts every prediction
and all 8,933 annotations (120,482 unique source bytes), including labels
outside the supported set. Its denominator differs from supported-label
benchmark reports. Missing annotations can inflate apparent over-redaction.
This development replay checks regressions and cannot establish accuracy
on unseen inputs.

Existing misses and false positives remain. Of 64 negative controls, Fast
redacted text in zero, Efficient in six and Balanced and Accurate in 24 each.
In a separate synthetic example, Efficient replaced the word `Email` before
a bare email address on both versions. It preserved the surrounding words
in `Please contact jane@example.com for details.` on both.

## Warm latency

Medians in milliseconds from two opposite-order pairs on the same 192
documents with one caller and six schedulers. The model runs used spaCy
CPU and Emily GPU with fallback disabled.

| Profile | p50, 0.4.0 → 0.5.0 | p95, 0.4.0 → 0.5.0 | p95 change |
| --- | ---: | ---: | ---: |
| Fast | 0.1085 → 0.1060 | 0.6310 → 0.6260 | −0.79% |
| Efficient | 0.4165 → 0.3950 | 2.1580 → 2.0725 | −3.96% |
| Balanced | 17.0720 → 17.0330 | 18.7440 → 18.6045 | −0.74% |
| Accurate | 33.8160 → 33.8825 | 37.3725 → 37.4885 | +0.31% |

No p95 increase exceeded 10%. The earlier Fast advisory compared 0.4.0
with 0.3.0. This replay establishes no further increase against 0.4.0.
Small timing differences can vary across runs and hardware.

## Checks and evidence

- Elixir 1.20.5 on OTP 29.2.1 passed 1,301 base checks and six real spaCy
  tests. The compatibility suites passed on 1.17.3, 1.18.4 and 1.19.5.
  All four runtimes passed the optional suite.
- The differential check found zero regressions in 24,576 cases. All
  11,008 callback isolation checks and 108 supplied cases passed. Each
  profile passed 779 operator and 352 privacy holdout cases.
- The minimum-runtime unpacked package check passed. Clean consumers on
  1.17.3 and 1.20.5 installed the same archive from a local Hex registry,
  compiled in production mode, exercised stdin redaction, prepared Efficient
  offline and passed seven doctests and two tests each.
- The [protocol](rc050/PROTOCOL.md), [results](rc050/results.json),
  [verification record](rc050/verification.json), [replay instructions](rc050/REPRODUCE.md)
  and [decision](v0.5.0.json) pin the comparison to tag `v0.4.0` and the
  local package snapshot `8c45d61`. The paired measurements used `dd48ca0`
  before a documentation link fix. Library, native code, assets, tooling,
  project and lockfile were identical. The final archive passed both
  consumer tests. Verify its checksum again before publishing.

---

# Obscura 0.4.0 release review

**Eligible for release.** The [release gate](../../docs/release-governance.md#verification)
verified the 0.4.0 archive built from `7ed62e6` against both clean consumer
installations. All mandatory checks passed. Fast p95 remains an advisory.
The `frozen_audit` field retains the initial timing alert. The final
`status` incorporates the review of that alert.

## Default profile and migration

The 0.3.0 [stable option table](https://github.com/hfiguera/obscura/blob/v0.3.0/docs/public-api-stability.md#stable-option-schemas)
documented `:regex_only` as the compatibility default. In 0.4.0, callers
that select it receive `:unknown_profile`. Omitted profiles now use
`:fast`. All four named stable profiles remain available.

The initial review held this change for the previous deprecation period.
The revised [pre-1.0 policy](../../docs/public-api-stability.md#deprecation-and-migration)
allows this intentional change in a minor release. The
[changelog](../../CHANGELOG.md#040) flags the break. The
[upgrade instructions](../../RELEASE_NOTES.md#upgrading-from-030) cover API
and CLI replacements, entity filters and effects on callbacks. The
[contract tests](../../test/obscura/public_api_contract_test.exs) exercise
the new default and the removed option. The archive and benchmark evidence
are unchanged.

Omitting the profile changed predictions or replacement ranges in 1,280
of 2,648 documents. The new default matched explicit Fast throughout.
It protected 33,387 additional annotated bytes and 378 extra bytes outside
annotations, with no losses of protected annotated bytes or exact matches.
Review callbacks, masks and entity filters before upgrading.

## Paired detection results

Each profile processed the same 648 generated, 1,500 Synth v2 and 500
Nemotron documents on both revisions. Exact matches require the same label
and byte boundaries. Micro F1 includes all 8,933 annotations, even those
outside a profile's entity set. A fully protected span has every byte
replaced, regardless of the predicted label. These development datasets
support regression testing only. They do not estimate accuracy on unseen
data or replace the [authoritative benchmarks](../authoritative/README.md).

| Profile | Exact matches, 0.3.0 → 0.4.0 | Micro F1 | Fully protected spans | Additional annotated bytes protected |
| --- | ---: | ---: | ---: | ---: |
| Fast | 3,501 → 3,560 | 53.71% → 54.40% | 3,730 → 3,797 | 773 |
| Efficient | 4,622 → 4,646 | 60.24% → 60.47% | 5,571 → 5,595 | 343 |
| Balanced | 5,152 → 5,169 | 66.71% → 66.88% | 5,807 → 5,824 | 240 |
| Accurate | 5,171 → 5,188 | 66.81% → 66.98% | 5,826 → 5,843 | 240 |

No profile lost an exact match or exposed a previously protected annotated
byte. Each gained ten exact card matches and six IBANs. The remaining gains
were names. All profiles removed four fewer unannotated bytes on Synth.
Fast also removed four additional bytes on Nemotron, consistent with spaces
between [separately labeled names](../person_names/README.md).

All four profiles recognized all 256 positive name controls exactly.
Of 64 negative controls, Fast masked text in 0 (previously 35), Efficient
in 6 (38), and Balanced and Accurate in 24 each (48 each). None introduced
a new negative hit. The residual false positives are relevant when choosing
a profile for short fields.

## Warm redaction latency

The table shows milliseconds for explicit profiles. Each pair ran on the
same host with six schedulers and one caller. The second pair reversed
the process order. Each cell is the median of the two process percentiles.
The workload used 192 length-stratified documents. Each process timed 7,680
Fast, 960 Efficient or 192 hybrid calls after warmup. Efficient used spaCy
on CPU. The hybrids used Emily on GPU with fallback disabled.

| Profile | p50, 0.3.0 → 0.4.0 | p95, 0.3.0 → 0.4.0 | p95 change |
| --- | ---: | ---: | ---: |
| Fast | 0.1145 → 0.1085 | 0.5415 → 0.6220 | +14.87% |
| Efficient | 0.4125 → 0.3840 | 2.0430 → 2.0300 | −0.64% |
| Balanced | 19.4930 → 17.0220 | 24.8955 → 18.5915 | −25.32% |
| Accurate | 34.8180 → 34.7225 | 42.0605 → 43.0270 | +2.30% |

Fast crossed the 10% review threshold. Two additional pairs confirmed a
p95 increase of 12.93% (0.557 → 0.629 ms). Only one of four individual
pairs exceeded 15%. Keep the original result and investigate the slowest
documents before setting latency targets. Balanced's baseline p95 varied
from 18.619 to 31.172 ms. Its apparent gain should not be treated as a
sustained speedup.

## Verification and provenance

- The original Elixir 1.20.5 and OTP 29.2.1 run passed 1,262 tests and
  six additional real spaCy tests. The policy review added one migration
  contract test. All 1,263 base tests passed on the rerun.
  Elixir 1.17.3, 1.18.4 and 1.19.5 passed
  compatibility CI. All four runtimes passed `mix ci.optional`.
- The CI differential found zero regressions in 24,576 cases. All 11,008
  callback isolation checks passed. All four profiles passed 779 operator
  cases and 352 generated privacy cases each. All 108 supplied checks passed.
- The two clean consumers installed the identical archive on 1.17.3 and 1.20.5
  through a local Hex registry. Both compiled in production mode, passed nine
  doctests and two tests, redacted stdin and prepared Efficient offline.
  Neither default installation loaded Nx, Bumblebee or the phone parser.
- The [protocol](rc040/PROTOCOL.md), [aggregate results](rc040/results.json),
  [verification record](rc040/verification.json), [reproduction steps](rc040/REPRODUCE.md)
  and [release decision](v0.4.0.json) cover this comparison. The tagged
  baseline is `8e7c863`. The named profile replay used `8bd8047` with the
  identical library, assets and dependency lock as the final package.
  The omitted-profile analysis, timings, privacy checks and package tests
  used `7ed62e6`. Only aggregate evidence is committed.

---

# Obscura 0.3.0 release review

**Eligible for release.** All mandatory checks passed. The
[release gate](../../docs/release-governance.md#verification) verified the
archive built from `86acbce` against the [candidate record](v0.3.0-candidate.json).
There are no blockers. The three advisories below require no sign-off.

The release changes update metadata and documentation. The recognizers are unchanged
from the last replay. The [original audit](../generalization/README.md)
remains on hold for its original revision.

## What changed after the audit

| Finding | Evidence | Decision |
| --- | --- | --- |
| Sentence-final IPv4 | [PR #57](../detection_error_analysis/ipv4.md) protected the 84 additional annotated addresses in the affected documents across all four profiles, preserving the periods. | Resolved for the reported cases |
| Hybrid disclosures | [PR #58](../detection_error_analysis/hybrid-disclosures.md) recovered 61 of 89 bytes per hybrid. [PR #59](../detection_error_analysis/clinical-admissions.md) recovered the remaining 28 without passing the hospital name to a location reader. | Resolved for the reported cases |
| Redaction outside annotations | The original Gretel result exceeded the allowance by 206 bytes per hybrid. The replay does not establish that all extra replacements were necessary. | Advisory |

These replays test the reported disclosures. The release makes no new
accuracy claim for unseen documents. The original samples, thresholds,
scores and decisions remain available below.

## Advisories

- **Partial addresses.** Two partial matches in PR #58 lowered Gretel
  exact precision from 76.105% to 76.076% per hybrid compared with its
  parent. Some address text remains visible. The narrower matches keep
  unverified neighboring fields out of location callbacks. Test complete
  address coverage and callback isolation together before widening them.
- **Balanced latency.** Compared with the parent of PR #59, p95 changed
  by −17.61% in one run order and +12.85% in the reverse order. The latter
  crossed the 10% threshold. A same-runtime comparison measured +1.72%.
  The variation remains unexplained. Measure p95 on the target hardware
  before setting a latency budget.
- **Redaction outside annotations.** The original 206-byte overage per
  hybrid may include useful text. Inspect date and street annotations
  before changing detection to reduce it.

## Candidate verification

- Local CI covered Elixir 1.17–1.20 and the optional dependency checks.
  On 1.20, 1,190 tests passed without spaCy and 1,196 with it, including
  18 doctests and 90 properties. The separate 17 opt-in model tests were
  excluded. No new model benchmark or independent holdout was run.
- The differential check found zero regressions in 24,576 cases.
  All 11,008 callback isolation checks passed.
- Clean consumer projects on 1.17 and 1.20 installed the tarball from
  an isolated local Hex registry. Both compiled in production mode,
  passed nine doctests and two smoke tests, redacted stdin, and verified
  the cached Efficient installation offline. The default installation
  loaded no Nx, Bumblebee or phone parser.

The archive was built with Elixir 1.20.5, OTP 29.2.1 and Hex 2.7.0 using
`mix hex.build` in a clean checkout. The SHA-256 is in the candidate
record. Rebuild from the reviewed files with the same tooling, or verify
the original archive directly. The governance files live outside the
package. See [verification commands](../../docs/release-governance.md#verification).

## Historical review from PR #56

<details>
<summary>Original assessment of 9eba24a, before the fixes in PRs #57–#59</summary>


The following assessment applies to `9eba24a` only. Its recommendation
for a new holdout predates the scoped replay policy.

**Review required.** Do not publish yet. There are two open
privacy decisions, one nonblocking quality follow-up and no recorded
risk acceptances. The available evidence establishes no nonwaivable
contract failure. It also does not establish that the losses are harmless.

The [original PR #55 audit](../generalization/README.md) still says
**hold** under its [frozen protocol](../generalization/PROTOCOL.md).
This retrospective assessment applied the original release policy to that
evidence. The policy was written after scoring. It does not change a
threshold, reclassify an annotation or replace the audit.

### Evidence and scope

The candidate is main after PR #54 (`9eba24a`), compared with v0.2.0
(`95c0290`). PR #55 (`7a4d9fb`) added evaluation files. Its application
code is identical to the candidate's. The [decision record](v0.3.0.json)
pins the exact [manifest](../generalization/manifest.json),
[measurements](../generalization/results.json), [controls](../generalization/controls.json),
protocol and audit narrative. This is a review of those runs. No new
model measurements or release approval are implied.

All four profiles gained precision, recall and full coverage on both
synthetic sources. Gains varied substantially. Hybrid recall rose 30.03
percentage points on Gretel and 0.57 on Urchade. Development controls
passed and no p95 increase exceeded the 10% review threshold. These
results support improvement overall, with limited evidence for any one
deployment.

The audit reports a passing clean main suite including stable API and
fixture checks, 17 optional model tests and three smoke evaluations.
It records no regressions in 24,576 differential cases and successful
callback, operator, vault and generated privacy checks. The earlier
independent privacy sample passed against its own references. These
checks do not establish coverage on every input.

### Eight failed checks across three findings

Profiles in each row saw the same underlying cases. The counts are per
profile. The coverage losses concern five distinct documents.

| Finding | Profiles | Source and failed check | Observed consequence | Classification |
| --- | --- | --- | --- | --- |
| IPv4 boundary | Fast, Efficient | Gretel, no losses | One nine-byte address now fully readable, six bytes newly visible | Review |
| Hybrid context | Balanced, Accurate | Gretel, no losses | Two location spans lost 13 and 21 bytes | Review |
| Hybrid context | Balanced, Accurate | Urchade, no losses | One location lost 27 bytes and one organization lost 28 | Review |
| Outside-label growth | Balanced, Accurate | Gretel, outside allowance | 4,643 additional bytes against an allowance of 4,437 | Track |

#### IPv4 boundary

Both versions missed the address before sentence punctuation. The tag
happened to mask six bytes as a date. Removing the period in a diagnostic
copy restored exact recognition on the candidate. The detector gap
predates this release, but a consumer of default redaction can now see
the complete address. No broken deterministic fixture was identified.

**Recommended next change for PR #57.** Correct the sentence boundary.
Require complete address replacement, preserved punctuation and negative
tests for dotted identifiers and extra octets. Avoid relying on a date
match. Deferral needs a documented decision about the effect of revealing
the complete address in the target workflows.

#### Hybrid context

Prioritize the impact review of these losses. The two hybrids each lost
89 bytes across four documents. Substring context recovered all four
previous location predictions in a diagnostic run. One was actually an
organization. Restoring substring matching globally risks unrelated
matches and could send an organization to a location operator.

Determine which values are identifying in the intended workflows and
what an unintended recipient could now read. Confirmed material exposure
requires remediation. Otherwise document the residual risk before
acceptance. Evaluate bounded evidence and operator isolation on separate
development examples if changing behavior.

#### Outside-label growth

The hybrid increase was 1.046 percentage points of input. The 206-byte
overage measures a possible loss of useful text. It cannot distinguish
unnecessary replacement from a correct detection missing a label. Retain
the failure and inspect date and street annotations separately. This
finding alone does not require delaying release or weakening detection.

### Limitations to track

Paired probes found no newly visible marked bytes. They did show gaps
with Spanish postal cues, international phone separators and day-first
weekdays. Markup and heading language also changed how much label text
survived. Retain these as format and utility limitations. Reassess their
severity for workflows that depend on these formats.

### What changes the decision

Resolve both privacy reviews with a verified fix or explicit, scoped
maintainer acceptance where the impact is judged nonmaterial. No
approval is inferred from merging this review. A product fix requires
new evidence for the resulting revision and a new independent holdout.
PR #55's documents are now regression evidence.

Use `--record eval/release_governance/v0.3.0.json` to reproduce this historical decision.

</details>
