# Obscura 0.3.0 release review

**Prepared for review.** The [candidate record](v0.3.0-candidate.json)
covers the package built from `018bd45`, based on PR #60. The release
changes update metadata and documentation. The recognizers are unchanged
from the last replay. The [original audit](../generalization/README.md)
remains on hold for its original revision.

## What changed after the audit

| Finding | Evidence | Decision |
| --- | --- | --- |
| Sentence-final IPv4 | [PR #57](../detection_error_analysis/ipv4.md) protected the 84 additional annotated addresses in the affected documents across all four profiles, preserving the periods. | Resolved for the reported cases |
| Hybrid disclosures | [PR #58](../detection_error_analysis/hybrid-disclosures.md) recovered 61 of 89 bytes per hybrid. [PR #59](../detection_error_analysis/clinical-admissions.md) recovered the remaining 28 without passing the hospital name to a location reader. | Resolved for the reported cases |
| Redaction outside annotations | The original Gretel result exceeded the allowance by 206 bytes per hybrid. The replay does not establish that all extra replacements were necessary. | Track as a utility issue |

These replays test the reported disclosures. The release makes no new
accuracy claim for unseen documents. The original samples, thresholds,
scores and decisions remain available below.

## Decisions before publication

No required check failed and no risk acceptance has been recorded.
The [release gate](../../docs/release-governance.md#verification) returns
`review_required` for two findings.

- **Partial addresses.** Relative to the parent of PR #58, Gretel exact
  precision fell from 76.105% to 76.076% per hybrid. The two partial matches
  leave some address text visible. Extending the matches would give a
  location operator access to unverified neighboring fields. Reviewers
  should weigh that boundary against workflows requiring complete addresses.
- **Balanced latency.** Relative to the parent of PR #59, the first standard
  comparison measured −17.61% p95 and the reverse order measured +12.85%.
  The latter crosses the 10% review threshold. A same-runtime comparison
  measured +1.72%. This does not establish a speedup or explain the
  variation. Reviewers should decide whether the uncertainty is acceptable
  for a release without a p95 guarantee.

Record decisions against the candidate and tested package. A decision
applies only to the named risk and does not authorize publication.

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

The following assessment applies to `9eba24a` only. Its recommendation
for a new holdout predates the scoped replay policy.

**Review required.** Do not publish yet. There are two open
privacy decisions, one nonblocking quality follow-up and no recorded
risk acceptances. The available evidence establishes no nonwaivable
contract failure. It also does not establish that the losses are harmless.

The [original PR #55 audit](../generalization/README.md) still says
**hold** under its [frozen protocol](../generalization/PROTOCOL.md).
This retrospective assessment applies the
[release governance policy](../../docs/release-governance.md) to that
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
