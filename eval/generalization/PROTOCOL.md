# PR #55 frozen release audit

Commit this protocol, the [input manifest](manifest.json), selection code
and probes before scoring. Compare v0.2.0 and main after PR #54 at the
exact revisions in the manifest. No recognizer changes, model tuning,
post-selection, rerolling, or policy changes during this audit. Any
subsequent fix needs a new blind sample. Keep source text, identifiers
and individual predictions private.

## Inputs in file order

1. Use the [Gretel train file and annotation rules](../release_candidate/README.md#fresh-sample)
   from PR #51. Reproduce and exclude its first 1,024 documents by normalized
   text. Take 2,048 unique alignable documents in SHA-256 order of original
   UTF-8 text, with source order breaking ties.
2. Use the [Urchade source](../independent_privacy/README.md#sampling-plan)
   pinned by the independent check. Exclude its earlier 512 documents.
   Take 512 unique documents in hash order of the space-joined tokens,
   without stratification. Convert inclusive token ranges to half-open UTF-8
   offsets. Map case-folded labels with the fixed [dictionary](freeze.py).
   For both corpora, treat unmapped spans as coverage-only. Address maps
   to location for comparability with the earlier Gretel evaluation.
3. Add 128 [paired probes](probes.py), 16 each for English/Spanish field
   headings, Markdown, line endings, byline suffixes, postal cues,
   international phone separators, URL markup and date order. Both weekday
   spans include Friday. Require full protection of the marked value for
   a coverage success. Record exact label and byte matches separately.
   Count pairs with both, left only, right only or neither successful,
   plus replacement bytes outside marked values. Include 64 negatives
   covering versions, counts, ratios and list headings. Count documents
   with any replacement and total replaced bytes.
4. Check all inputs against the 13,344 earlier inputs in PR #51 using
   NFKC, case folding and whitespace collapse. Reject overlaps between
   the two new external selections and with prior selections. The authored
   probes deliberately include whitespace equivalents and reuse known
   failure patterns. They test specific expectations and are not blind.

Both external sources are synthetic and their families have been used
before. Independence is at document level. Templates may recur and model
pretraining overlap is unknown. Report results separately by source.

## Decision before seeing results

Use [PR #51's criteria](../release_candidate/README.md#decision-rules-frozen-before-scoring)
for **each** of Fast, Efficient, Balanced and Accurate, offline with locked
dependencies, identical caches and toolchain, and no hybrid GPU fallback.

- Apply all four original checks independently on **each external sample**.
  No previously protected annotated byte can become visible in any document,
  even for unmapped labels. Require nondecreasing pooled exact precision
  and recall on the eight mapped labels. Growth in the fraction of input
  bytes replaced outside all annotations must be at most one percentage
  point. Use default analysis, public redaction and the unchanged PR #51
  scorer. Report full, partial, exposed and outside counts. Never average
  away a failure on one source or profile.
- For the paired probes require zero newly exposed marked bytes against
  the tag. For negatives require no increase in documents with replacements
  or replaced bytes per profile. Other paired comparisons are diagnostics.
  The probes are correlated examples, not independent population estimates.
- Require all test and privacy checks on main, including spaCy, optional
  model tests, differential, operator, generated holdout and independent
  privacy checks. On the three development datasets require nondecreasing
  pooled full coverage and fixed eight-label precision per profile.
  Report the detection error benchmark separately.
- Follow PR #51's four alternating one-caller pairs per profile with 32
  warm-ups and 192 documents on six schedulers. Keep other model jobs
  idle during timings. Report median p50, p95, throughput and memory.
  Flag median p95 growth above 10% for review before release.
- A missing or incompatible run, a failed requirement or an unresolved
  latency flag means hold. A pass permits considering a release, without
  certifying safety for production. Publish aggregates and failure counts
  even when the decision is hold.
