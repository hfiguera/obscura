# Release checks

A candidate is **eligible** when all mandatory checks pass and no blocker
remains. **Advisories** describe known tradeoffs. They stay visible in the
[release report](../eval/release_governance/README.md) and require no sign-off.

## What stops a release

- A failure in the test suite, [stable API](public-api-stability.md),
  deterministic fixtures, operator isolation, privacy controls or installation
  in a clean consumer project.
- An unresolved disclosure in a supported workflow or unauthorized access
  through a callback, vault or mask. Report security issues through the
  [private reporting process](../SECURITY.md).
- Missing, inconsistent or changed evidence, including a package that
  differs from the archive tested in the consumer projects.

Fix and verify blockers before release. An advisory cannot waive a failed
check. Record a blocker discovered outside the measured checks with an
empty `checks` list.

## Compatibility review

Apply the [versioning policy](public-api-stability.md#versioning-policy-below-10)
to the proposed release. Patch releases preserve the stable contract. For
a pre-1.0 minor release with an intentional breaking change, check the
changelog, migration instructions, replacement contract tests and regression
evidence. Record the decision in the release review. Missing migration
guidance or an unintended break still blocks publication.

For 0.5.4 the [paired replay](../eval/release_governance/rc054/REPRODUCE.md)
requires identical default results against v0.5.3. Test label scoping,
capture selection and reversible redaction on each stable profile with
the offline assets. See the [upgrade notes](../RELEASE_NOTES.md#updating-from-053)
for existing pattern maps.

For 0.5.3 the [paired replay](../eval/release_governance/rc053/REPRODUCE.md)
requires unchanged predictions and replacement ranges for default requests
on all four profiles. Separate checks cover per-call rules and model
selection. Review the [upgrade guidance](../RELEASE_NOTES.md#updating-from-052)
for explicit servings and disabled built-in rules.

For 0.5.2 the [paired replay](../eval/release_governance/rc052/REPRODUCE.md)
checks all four selections against v0.5.1. Fast and Efficient must reproduce
the reviewed postal changes, including output hashes on fresh and reused
workers. Balanced and Accurate must retain their previous results. The
[patch notes](../RELEASE_NOTES.md#updating-from-051) describe match boundaries
and batch input ownership.

For 0.5.1 the [paired replay](../eval/release_governance/rc051/REPRODUCE.md)
checks strict option handling, omitted-profile parity with Fast, the three
prior selections and the full Gretel held-out split. Review changed match
boundaries and operator inputs using the [patch notes](../RELEASE_NOTES.md#updating-from-050).

For 0.5.0 the `migration_guidance` check covers strict option validation
and the move of seven experimental commands to a source checkout. Follow
the [upgrade checklist](../RELEASE_NOTES.md#upgrade-checklist). The
[paired replay](../eval/release_governance/rc050/REPRODUCE.md) checks that
valid requests preserve predictions and replacement ranges, including
when callers omit the profile.

## Recording findings

Freeze the baseline, candidate, datasets, profiles, checks and thresholds
before scoring. Compare the visible output and byte ranges privately.
Distinguish newly readable sensitive data from an existing miss or a loss
of useful text. Publish only aggregate evidence and safe examples.

Account for each flagged comparison exactly once. Record its impact,
rationale, owner and follow-up. Use `block` when a supported guarantee is
at risk. Use `advisory` for nonblocking tradeoffs such as variable latency
without a latency guarantee. The [benchmark rules](benchmark-status.md#regression-policy)
still apply to benchmark claims and promotion.

Keep the original audit intact. Regression tests and replays can verify
specific fixes. Check adjacent fields, newly exposed bytes and operator
access. Replays cannot establish accuracy on unseen inputs. Use a fresh
independent sample for that claim.

## Verification

Run these commands from the repository root with Python 3.10 or newer.
The first two check the tests and evidence in CI. The last command checks
the release against the exact archive installed in the consumer projects.

```sh
python3 -B -m unittest discover -s eval/release_governance
python3 -B eval/release_governance/review.py
python3 -B eval/release_governance/review.py --gate --package obscura-0.5.4.tar
```

Check the candidate revision and the recorded results against the test
reports. The verifier checks the [0.5.4 release record](../eval/release_governance/v0.5.4.json),
its pinned comparison and test evidence, and the archive SHA-256. The
ordinary review reads frozen evidence and requires no model.

For the current eligible release, `--gate --package` also runs the
[operator isolation check](../eval/release_governance/reader_gate.exs)
on a verified copy of the archive. Install [Efficient](efficient.md#install-once-prepare-at-startup)
first. The check uses Elixir and `Mix.install` in a temporary directory.
Dependencies may need network access. Inference uses local assets.
The check compares actual callback arguments and protected output against
literal synthetic examples, independently of the model's reported offsets.
It covers direct and structured redaction, single and batch analysis followed
by anonymization, and both default and location-only selection.

Fourteen examples require exact callback inputs, including cases where
the model predicts a whole mixed field or assigns a location label to a
security answer. Another 688 generated cases
check allowed values, including cases where the operator must never run.
Unexpected reads, duplicate reads beyond the allowed count and visible
protected values fail the check. It reports withheld reads separately
because the model can disagree with the deterministic classification.
Review these differences for lost functionality and uneven results across
formats. Use fresh inputs to evaluate general accuracy.

The published 0.5.4 archive **fails this new check** on the adjoining PIN.
Its original review stays intact. A failed live check blocks publication
even if the frozen review was eligible. To check a new candidate, test the
new archive and update the release record, revision and checksum. The [release review](../eval/release_governance/README.md)
explains the comparison scope and unresolved findings.

A normal verification run checks the integrity of a review even when
its verdict is blocked. Require a successful `--gate` run with the exact
tested tarball before publishing.

| Gate exit code | Meaning |
| --- | --- |
| 0 | Eligible, with the tested package verified |
| 1 | A blocker remains or the package argument is missing |
| 2 | Invalid evidence, unreadable file or checksum mismatch |

For 0.5.3 use `--record eval/release_governance/v0.5.3.json` with the 0.5.3 archive.
For 0.5.2 use `--record eval/release_governance/v0.5.2.json` with the 0.5.2 archive.
For 0.5.1 use `--record eval/release_governance/v0.5.1.json` with the 0.5.1 archive.
For 0.5.0 use `--record eval/release_governance/v0.5.0.json` with the 0.5.0 archive.
For 0.4.0 use `--record eval/release_governance/v0.4.0.json` and the
corresponding archive for its gate. For 0.3.0 pass
`--record eval/release_governance/v0.3.0-candidate.json` and, for its gate,
the corresponding 0.3.0 archive. To reproduce the earlier historical assessment, use
`--record eval/release_governance/v0.3.0.json` without a package.
Its original review rules and verdict apply only to that revision.
Use `--audit DIRECTORY` to verify the same evidence in a different location.
