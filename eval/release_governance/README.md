# v0.3.0 risk reassessment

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

## Evidence and scope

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

## Eight failed checks across three findings

Profiles in each row saw the same underlying cases. The counts are per
profile. The coverage losses concern five distinct documents.

| Finding | Profiles | Source and failed check | Observed consequence | Classification |
| --- | --- | --- | --- | --- |
| IPv4 boundary | Fast, Efficient | Gretel, no losses | One nine-byte address now fully readable, six bytes newly visible | Review |
| Hybrid context | Balanced, Accurate | Gretel, no losses | Two location spans lost 13 and 21 bytes | Review |
| Hybrid context | Balanced, Accurate | Urchade, no losses | One location lost 27 bytes and one organization lost 28 | Review |
| Outside-label growth | Balanced, Accurate | Gretel, outside allowance | 4,643 additional bytes against an allowance of 4,437 | Track |

### IPv4 boundary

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

### Hybrid context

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

### Outside-label growth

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

## What changes the decision

Resolve both privacy reviews with a verified fix or explicit, scoped
maintainer acceptance where the impact is judged nonmaterial. No
approval is inferred from merging this review. A product fix requires
new evidence for the resulting revision and a new independent holdout.
PR #55's documents are now regression evidence.

Follow the [verification instructions](../../docs/release-governance.md#verification).
The integrity command succeeds on this record. The release check exits
1 with `review_required`.
