# Hospital disclosure and clinical admissions

The [hybrid disclosure review](hybrid-disclosures.md) left one 28-byte
hospital name readable. **Balanced and Accurate now cover all 28 bytes
as an organization.** The baseline is main after PR #58 (`452c8c0`). The replay, development
benchmarks and paired timings use `61d5e0f`. A follow-up (`b8b1693`)
forwards explicit caller options that these default runs omit. No
source records or per-document predictions are included.

## Why this case warrants a fix

We revisited the original language and the annotation before mapping.
The Portuguese sentence explicitly describes a patient's admission for
treatment. The original label is `organization`. The eight-label audit
maps that label to `other`, which preserves its coverage measurement
but excludes it from strict detection scoring.

This relationship matters. A recipient who can link the record to a
person could learn where that person received care. The previous
review correctly rejected the facility name alone as a reason to
authorize a location reader. It overlooked the admission phrase as
independent evidence of the institution's role.

The primary model supplied the exact name as a facility (`FAC`) above
its threshold. The default whole-word matcher found no external cue.
On main, switching to substring matching hid the name by letting the
word inside the prediction supply context. That also gave a custom
location operator all 28 bytes.

| Whole-word request, each hybrid | Main | Candidate |
| --- | --- | --- |
| Default replacement | 0/28 bytes | 28/28 bytes |
| Organization and location readers | Neither received the name | Only the organization reader received the name |
| Organization only | No match | Exact provider name |
| Location only | No match | No match |

Explicit substring mode retained its previous behavior on this case.
The [new rule](../../docs/context-enhancement.md#clinical-admissions)
requires a qualifying prediction, a named healthcare institution and
an adjacent admission phrase. It keeps model scores and byte ranges.
No name, record identifier or model threshold was fitted to the case.

## Operator isolation

Accurate can propose part of a provider name as a secondary location.
We reproduced this with a primary organization prediction for
`Willow Hospital` and a secondary location prediction for `Willow`.
An early implementation gave a location callback the first word.
The final implementation keeps the secondary replacement obligation
while preventing that callback from reading the overlapping text.
It leaves the cascade trigger based on the original primary predictions.

The [regression tests](../../test/obscura/profile/clinical_admission_test.exs)
cover nested predictions, organization-only and location-only requests,
batch analysis, Unicode offsets, model thresholds, explicit policies,
allow lists, adjacent fields and vault round trips.

While checking latency we found that `redact` dropped explicit
`context_policies` before calling the analyzer. A caller could get no
matches from `analyze` and still invoke a reader through `redact` with
the same options. The follow-up passes policies through both string
and structured redaction. Structured redaction now also passes through
`context_prefix_count`. This applies to all explicitly configured
policies. The final test runs include both entry points.

## Separate real-model examples

We authored 120 examples before implementing the rule. Both hybrids
returned the same counts. The targets are the specified names. A full
replacement can include additional characters, while an exact
organization match must have the intended type and both boundaries.

| Group | Examples | Fully replaced | Exact organization matches |
| --- | ---: | ---: | ---: |
| Explicit admission | 48 | 15 → 27 | 14 → 26 |
| Other provider mentions | 48 | 21 → 21 | 20 → 20 |
| Other institutions and places | 24 | 11 → 11 | 10 → 10 |

Eleven gains came from facility predictions and one from a gated
organization prediction. The primary recognizer returned no overlapping
prediction after thresholding for the 21 remaining misses. The rule
cannot protect a provider the recognizer missed. Fourteen existing
exact organization matches also gained admission metadata. None of
the 72 comparison examples changed. These are controlled examples
designed to test the mechanism, with no estimate of production prevalence.

## Replay of PR #55

The 2,880-document baseline reproduced the [PR #58 results](hybrid-disclosures.md).
The only prediction and replacement changes were the exact 28-byte
provider range in one Urchade document on each hybrid. Neither profile
lost previously protected bytes or increased replacement outside
annotations. No paired probe or negative control changed. Fast and
Efficient were unchanged throughout, including the exposed provider.

| Metric per hybrid | Main | Candidate |
| --- | ---: | ---: |
| Fully covered Urchade annotations | 918 | 919 |
| Partially covered Urchade annotations | 410 | 410 |
| Exposed Urchade annotations | 2,948 | 2,947 |
| Recovered bytes from the original four cases | 61/89 | 89/89 |

The eight-label precision and recall checks were unchanged on both
sources. The hospital is outside that detection label set. This
comparison preserves PR #58's precision tradeoff on two partial
addresses. Some bytes in those addresses were already exposed before
the regressions. Recovering the 89 bytes does not fully protect them.

## Verification

- The full suite passed 1,170 tests without spaCy and 1,176 with it,
  including 90 properties. All 17 optional model tests and three smoke
  evaluations passed. The security suite passed 19 tests on each of
  seeds 101, 202 and 303.
- Local `mix ci.base` passed. ExDoc retained the warning for the hidden
  `Obscura.Internal.CoverageSpan.t()` type. The release, generalization
  and governance tools passed 29 tests.
- Differential testing found no regressions in 24,576 cases. All
  11,008 callback isolation checks, 3,224 operator cases and 1,408
  generated privacy cases passed.
- The separate [512-document privacy report](../independent_privacy/README.md)
  matched PR #58. No profile lost previously protected bytes against
  either historical reference. All 256 isolation probes passed.

The [detection error benchmark](README.md) and separate public redaction
and precision run reproduced every PR #58 dataset result on all four
profiles. Each processed 2,648 documents and 8,933 annotations. We
verified identical dataset selections and model runtime metadata with
Emily GPU inference and no fallback on both hybrids. The archived
development run used `4a1e2d0`, whose library, dependencies and runners
are identical to `452c8c0`. These development sets give no evidence
of wider gains for clinical text.

## Latency

Four alternating pairs per profile compared `452c8c0` with `61d5e0f`
on an Apple M4 Max with six BEAM schedulers, one caller and no competing
model jobs. Each run used 32 warm-up documents and the same 192-document
workload. Fast processed 7,680 requests, Efficient 960 and each hybrid
192 per run. The table gives medians across runs.

| Profile | p50 (µs) | p95 (µs) | p95 change | Requests/s |
| --- | ---: | ---: | ---: | ---: |
| Fast | 115 → 116.5 | 545 → 533 | −2.20% | 5,164.96 → 5,199.37 |
| Efficient | 405 → 416.5 | 1,957 → 2,049 | +4.70% | 1,533.62 → 1,497.55 |
| Balanced | 28,284.5 → 22,616.5 | 35,746.5 → 29,451.5 | −17.61% | 36.10 → 46.04 |
| Accurate | 58,196.5 → 58,039.5 | 87,967.5 → 91,803.5 | +4.36% | 17.84 → 18.15 |

No median p95 increase crossed the 10% review threshold in this run.
Efficient was slower in all four pairs, although it does not use the
clinical rule. Balanced was slower in one pair and Accurate in two.

We repeated the hybrids with the starting revision reversed.
Balanced p95 rose **12.85%** (61,585 → 69,500.5 µs), above the
10% review threshold. Accurate fell 7.01% (95,257.5 → 88,583.5 µs).
Across both runs Balanced was slower in four of eight pairs. Its
baseline p95 ranged from 18,543 to 69,679 µs. The first result alone
cannot establish a speedup.

### Admission-specific timing

The digest-verified standard workload contained no matching admission
verbs. We therefore repeated the timing procedure on the 48 authored
admissions, one request per example after 32 warm-ups. This exploratory
workload measures the path that produced 27 replacements on the
candidate compared with 15 on main. Each row summarizes four pairs.

| Profile and order | p95 (µs) | Change | Pairs slower |
| --- | ---: | ---: | ---: |
| Balanced, main first | 27,248.5 → 40,389.5 | +48.23% | 3/4 |
| Balanced, reversed | 26,397 → 33,886.5 | +28.37% | 2/4 |
| Accurate, main first | 112,332 → 117,218.5 | +4.35% | 2/4 |
| Accurate, reversed | 106,626.5 → 101,681.5 | −4.64% | 2/4 |

To isolate Balanced's classification cost, we captured the primary
recognizer's post-threshold predictions and timed the new classification
function over 100 passes. Its p95 was 3.0 µs on the standard workload
and 8.6 µs on the admissions. Replaying the same admission predictions
through `FakeServing` on both revisions reproduced the replacement counts.
With four alternating pairs of 2,400 requests each, median p50 went
from 126.9 to 135.9 µs and median p95 from 170.4 to 157.1 µs.
These checks exclude model inference.

We then alternated the rule off and on within the same loaded Balanced
runtime, reversing the order per example and per pass. Ten passes gave
480 requests per condition. Limiting the prefix to one token disabled
the rule on this workload. Median latency was 17.445 ms off and
17.327 ms on. P95 was 29.959 ms off and 29.849 ms on.

The first attempt to disable the rule through a custom policy produced
27 replacements in both conditions and failed the count check. We
excluded those timings and fixed option forwarding. On `b8b1693`, an
explicit `context_policies: %{organization: %{}}` disabled the default
rule as intended. We verified 150 replacements with the override and
270 with defaults over ten passes. P95 was 44.414 ms with the override
and 45.180 ms with defaults (+1.72%). The 120 examples and original
case also reproduced their earlier results with default settings.

**Keep Balanced latency under review.** The same-runtime comparisons
and isolated classification costs do not explain the much larger
differences across processes. The end-to-end measurements remain
flagged. Repeat on a controlled host and separate model inference from
postprocessing before attributing the difference to a particular stage.

## Release assessment

The original hospital regression now has a tested fix. The earlier
[IPv4](ipv4.md) and [hybrid](hybrid-disclosures.md) recoveries also
survived this replay. Keep the [frozen audit](../generalization/README.md)
and [historical review](../release_governance/README.md) intact.

The next release decision needs a fresh independent comparison against
v0.2.0 with the protocol frozen before scoring. Review the Balanced
latency flag, the precision cost of the partial addresses and the
earlier outside-label growth.
The reused documents and authored examples establish regression
coverage only. They cannot establish coverage for all clinical narratives
or support a general claim of multilingual recognition.

## Reproduction

Use the [offline setup](../generalization/REPRODUCE.md) with separate
checkouts of `452c8c0` and `61d5e0f`. Keep source text, values passed to
operators and individual observations private.

1. Rebuild the [PR #55 sample](../generalization/manifest.json) with
   `freeze.py`. Match the source document privately to the original
   tokenized input to inspect the unmapped label. Verify that the sole
   28-byte `other` span containing the word hospital is the case from
   PR #58. Compare default replacement and the target bytes passed to
   custom organization and location operators for each entity scope.
   Repeat with `context_match: :substring` as a diagnostic.
2. Run [ReleaseSample.run/2](../release_candidate/sample.exs) on both
   revisions with the same verified digest. Check revisions and profile
   sets, then compare ordered predictions and source ranges per row.
   Use `load_sample`, `split` and `assess` from
   [audit.py](../generalization/audit.py) per profile. The original CLI
   pins the older audit revisions.
3. For the examples below, join each prefix, name and suffix with no
   extra space before punctuation. Run both hybrid profiles offline.
   Check for an exact organization span, any location overlap and
   complete replacement of the target name through the public APIs.
   Inspect primary NER predictions with the serving's label map,
   thresholds and policy before context filtering.
4. Run the [development benchmarks](README.md#reproduce) and
   [privacy controls](../generalization/REPRODUCE.md#run). Use one caller
   for [latency](../redaction_coverage/performance.exs) and alternate
   the first revision in each pair. Keep other model jobs idle.
   For the exploratory timing, substitute the 48 admission sentences
   below for the usual inputs in a temporary copy of the latency runner.
   Iterate sentence first, then name, in the listed order. Verify 15
   replacement items per run on main and 27 on the candidate.

### Authored examples

Cross each of the following twelve sentences with these eight names
for 96 inputs. They are Hospital Santa Clara, Hospital Regional de
Coimbra, Clínica São Lucas, Hospital São José, Mercy Hospital,
Riverbend Clinic, Pinecrest Medical Center and Northside General Hospital.

| Admission | Other mention |
| --- | --- |
| The patient was admitted to NAME for surgery. | The invoice was paid by NAME. |
| She was hospitalized at NAME. | La dirección de NAME. |
| O paciente foi internado no NAME para tratamento. | Turn left near NAME. |
| Foi internada na NAME ontem. | Visiting NAME. |
| El paciente fue ingresado en el NAME ayer. | The report mentions NAME. |
| Fue hospitalizada en NAME. | O contrato foi assinado pelo NAME. |

For the remaining 24 inputs, cross `Admitted to NAME.`,
`Foi internada na NAME.` and `Fue ingresado en NAME.` with Cedar
University, Colegio Santa Clara, Riverbend Bank, Lakeside Bus Station,
Union Square, Acme Holdings, Museu Regional and Central Library.
