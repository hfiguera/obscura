# Release decisions

Keep two answers for each candidate. The **audit** reports whether the
candidate satisfied the criteria frozen before scoring. The **release
review** records which changes affect a supported use case, what can
go wrong, and who must act. Publish both. A favorable review cannot
turn a failed audit into a pass.

This policy applies to release decisions starting with the
[v0.3.0 review](../eval/release_governance/README.md). It leaves the
[benchmark regression and promotion rules](benchmark-status.md#regression-policy),
[public API contract](public-api-stability.md) and
[security reporting process](../SECURITY.md) in force.

## Classify the consequence

| Classification | Examples | Effect |
| --- | --- | --- |
| Block | Broken stable contract, lost critical deterministic fixture, unauthorized access through a callback, vault or mask, failed required test or privacy control, confirmed material disclosure introduced in a supported workflow | Stop. Fix and verify on a new candidate. Risk acceptance cannot clear a blocker. |
| Review | Newly exposed annotated bytes, uncertain model-boundary changes, declines in precision or coverage, negative-control failures, flagged latency | Pause for an impact assessment. Fix, escalate to block, or document a maintainer's acceptance for this release. |
| Track | Growth outside annotations reviewed as a utility issue with no established disclosure or contract failure | Record impact, rationale, responsible area and follow-up. This alone does not prevent release. |
| Known limitation | Unchanged weakness or unsupported format found in a diagnostic probe | Document scope and prioritize by user impact. Escalate if a supported guarantee is affected. |

Incomplete, inconsistent or stale evidence prevents a decision. An
unresolved **review** keeps the release pending, but permits resolution
through judgment. A **block** requires remediation. **Eligible** means
the recorded risks permit release consideration. Publication still
requires the normal release process.

## Review procedure

1. Before scoring, identify the exact baseline and candidate, supported
   workflows, profiles, datasets, checks and thresholds. Freeze them.
   Keep failed runs and do not tune on a blind sample. Use a fresh
   independent sample for any new claim about performance on unseen
   inputs. For a bounded correction, follow the replay procedure below.
2. Check required tests, API compatibility, deterministic fixtures and
   operator isolation. Inspect the actual output and source byte ranges
   privately. Report possible vulnerabilities through the private process.
   Publish only aggregate evidence and safe reproductions.
3. Account for every failed check exactly once. Group profiles only when
   they share the same cause. A confirmed blocker found outside the
   measured checks must also be recorded, with an empty `checks` list.
   Keep profile and dataset counts separate.
   Review the sensitivity of the value, remaining readable content,
   identifiability, context, intended recipients and whether the change
   affects a supported workflow. Compare both versions. Distinguish an
   existing miss, accidental masking under another label, a newly
   introduced disclosure and a loss of useful text.
4. Treat a newly readable sensitive value in a supported workflow as
   material when it enables identification or exposes protected content
   to an unintended recipient. Escalate confirmed material disclosures
   even if the detector is probabilistic or the aggregate score improved.
   An uncertain impact stays in review. Do not offset a loss with gains
   elsewhere or use byte count alone to infer severity.
5. For over-redaction, review annotation completeness and the effect of
   removing useful content. The original thresholds remain visible. Only
   a reviewed outside-label finding can be classified as tracking in
   this audit format. Record diagnostic limitations separately.
6. Publish the audit, review, owners, open risks and next decision. A
   maintainer must review each proposed acceptance. Record the actual
   decision, residual risk, rationale, scope and when to revisit it.
   Never carry acceptance forward to a different release, candidate or
   set of failed checks. A changed product requires new evidence.

## Reviewing fixes to known cases

A follow-up can resolve a specific disclosure with a regression test and
a replay of the affected inputs. Check the visible output, newly exposed
bytes, adjacent fields and access by callbacks and vaults. Carry forward
any unresolved failures and record new tradeoffs separately. A replay
cannot change the original audit result, promote a benchmark or establish
generalization. If the release relies on wider performance claims, collect
fresh independent evidence before making them.

The [0.3.0 follow-up](../eval/release_governance/v0.3.0-candidate.json)
pins the original decision, three replay reports and the tested Hex
tarball. It covers only the two original disclosure findings. The
outside-label finding remains tracked. The precision and latency changes
are separate reviews. Required checks include installation in a clean
consumer. A package change needs a new pin, verification and fresh
decisions. Documentation outside the package can record the review
without changing the package.

## Verification

The [review tool](../eval/release_governance/review.py) uses Python 3.10+
and the standard library. Run from the repository root.

```sh
python3 -B -m unittest discover -s eval/release_governance
python3 -B eval/release_governance/review.py
python3 -B eval/release_governance/review.py --gate --package obscura-0.3.0.tar
```

The first two commands verify the policy tests and record integrity in
CI. A correctly reported hold is valid evidence. For the release check,
supply the exact archive tested in the consumer. The verifier compares
its SHA-256 with the candidate record. A different Hex version or an
unclean source tree can change archive bytes. The gate requires the
verified artifact even if all review items have decisions. It exits 0 for
eligible, 1 for blocked, pending review or a missing package argument,
and 2 for invalid evidence. Always verify that the reported candidate is
the code being released. These commands do not run models or publish a
package.

For the historical audit, pass `--record eval/release_governance/v0.3.0.json`
without a package. For a new full audit, copy the [versioned record](../eval/release_governance/v0.3.0.json)
and supply `--record PATH --audit DIRECTORY`. Preserve earlier decisions
and their inputs. Use the same aggregate schema or review the verifier
before changing it. Pin the manifest, protocol, report and both result
files by SHA-256. Record required check outcomes from the test reports.
An unclassified failure, duplicate assignment, wrong revision or changed
evidence invalidates the review.

An optional `acceptance` object is valid only on a review item. Record
`maintainer`, `decision_url`, ISO `date`, `release`, `candidate`, the exact
`checks`, `residual_risk` and `revisit`. Follow-up decisions must also
match the candidate's `package_sha256`. The record's rationale should
explain why the risk is acceptable. The verifier checks structure and
scope. Reviewers must authenticate the decision, confirm the evidence
pins against the original audit and verify the required check outcomes.
The tool cannot determine materiality or grant approval.
