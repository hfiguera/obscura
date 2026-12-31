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
