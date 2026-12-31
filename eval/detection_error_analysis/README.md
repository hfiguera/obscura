# Detection error analysis

The [aggregate report](results.json) measures default detection and replacement
on the same 2,648 documents and 8,933 annotations for each stable profile. Its
purpose is to identify which recognition changes could protect more source
text and which would mainly change labels or boundaries. These are synthetic
benchmarks. A count of gaps does not estimate risk in a particular deployment.

The [street address comparison](street-addresses.md) measures PR #46
against this baseline. The [phone comparison](phones.md) measures the
next change against PR #46. The [URL comparison](urls.md) measures
coverage and match boundaries against PR #47. The [date and time
comparison](dates.md) measures the next change against PR #48. The
[hybrid location comparison](hybrid-locations.md) revisits the coverage
loss identified in PR #51. The [date and time precision analysis](date-time-precision.md)
measures weekday and timestamp boundaries against PR #52. The
[excess redaction analysis](excess-redaction.md) compares contact block
coverage with PR #53 and the original release allowance. The
[IPv4 comparison](ipv4.md) measures sentence boundaries against PR #56
and replays the affected documents from PR #55. The
[hybrid disclosure review](hybrid-disclosures.md) examines the four
remaining cases and measures what location operators can read. The
[clinical admission review](clinical-admissions.md) follows up on the
hospital disclosure and tests which operators can read provider names.

## Findings on the PR #44 baseline

All profiles requested the same 14 labels. Of 8,933 annotations, 7,378 fell
within that request and 1,555 fell outside it. The table uses all default
predictions for strict precision and the 7,378 supported spans for strict
recall. The first four count columns sum to 7,378 in each row.

| Profile | Exact | Offset mismatch | Wrong type | Missed | Predictions | Unmatched with no gold overlap | Precision | Recall |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 2,851 | 213 | 81 | 4,233 | 3,526 | 21 | 80.86% | 38.64% |
| Efficient | 3,972 | 566 | 478 | 2,362 | 5,836 | 108 | 68.06% | 53.84% |
| Balanced | 4,502 | 478 | 248 | 2,150 | 5,935 | 112 | 75.86% | 61.02% |
| Accurate | 4,521 | 479 | 257 | 2,121 | 5,969 | 112 | 75.74% | 61.28% |

The next table includes all annotations. Each profile processed 120,482
unique annotated bytes. The independent [coverage run](../redaction_coverage/README.md)
matched coverage by entity, documents with gaps and replacement byte counts
for all 12 profile and dataset combinations.

| Profile | Fully covered | Partial | Exposed | Documents with gaps | Uncovered bytes | Replaced bytes outside labels |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 3,143 | 179 | 5,611 | 1,781 | 72,455 | 583 |
| Efficient | 4,998 | 421 | 3,514 | 1,438 | 52,446 | 2,176 |
| Balanced | 5,220 | 353 | 3,360 | 1,330 | 48,968 | 2,579 |
| Accurate | 5,239 | 363 | 3,331 | 1,327 | 48,755 | 2,579 |

The separate eight-label precision control reproduced PR #44's exact
matches over predictions for Fast (1,691/2,038), Efficient (2,812/4,356),
Balanced (3,018/3,996) and Accurate (3,037/4,030). Restricting the analyzer
request changes which spans compete during detection.

## Recommended follow-ups

1. **PR #46 — address components.** Addresses account for the most uncovered
   span bytes in every profile (13,373–16,997). Of 1,456 address annotations,
   772–807 have a gap. Between 215 and 220 fully exposed spans contain only
   digits. Start with house numbers, units and postal codes tied to nearby
   street or locality evidence. Test unrelated order IDs, standalone numbers,
   adjacent credentials and separate operator callbacks. Track newly protected
   bytes and extra replacements outside annotations on an independent holdout.
2. **PR #47 — phone boundaries and context.** All profiles leave 95 phone
   spans exposed and 13 partial. All 13 partial spans start with an international
   prefix and 44 exposed numbers have fewer than ten digits. Test prefix
   retention first, then short numbers with clear phone context. Keep timestamps,
   version numbers and identifiers as negatives.
3. **PR #48 — URL boundaries.** All 165 URLs overlap a replacement, yet
   59–60 remain partial. In every profile, 24 URLs match a domain and 18
   match an IP address in the wrong-type pass. Measure how much of the path
   and query survives before extending coverage. Preserve adjacent punctuation
   and other fields.
4. **PR #49 — date and time scope.** Each profile misses 360 date/time
   annotations completely. These include 124 standalone time labels and 67
   four-digit values, which can overlap. Evaluate explicit date formats and
   labeled fields separately from ambiguous years and bare clock times.

**Separate scope decision.** All nine API keys and at least 70 of 71 passwords
are fully exposed under every default profile. These labels fall outside the
default request. For log sanitization, prioritize an explicit credential policy
and independent evaluation before relying on these profiles for secrets.

**Keep current safeguards.** Every exact candidate removed by conflict
resolution was a fully covered person span (113 in Efficient, 49 each in
Balanced and Accurate). Relaxing primary model score floors recovered only
50 exact candidates in Balanced and 45 in Accurate, including just one
organization per profile. Test precision on held-out data before changing
any score floor. All profiles also left 67 invalid-Luhn annotations exposed.
Handle verification codes and SWIFT/BIC labels separately while retaining
card and IBAN validation.

## Reproduce

Run a local check on a committed selection without model weights.

```sh
mix run eval/detection_error_analysis/run.exs \
  --profile fast --dataset generated_large_template_heldout
```

Repeat either flag to select several profiles or datasets. Omitting both
runs the full matrix. Set up the [frozen selections and offline model
caches](../redaction_coverage/README.md#reproduce) first. The runner checks
dataset hashes and sample order, prepares profiles offline and disables Emily
fallback. Run the second command as an independent coverage and precision check.

```sh
export MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
mix run eval/detection_error_analysis/run.exs \
  --output eval/reports/detection-error-analysis.json
mix run eval/redaction_coverage/run.exs --with-precision \
  --output eval/reports/redaction-coverage.json
```

## How to read the report

Each entry in `profiles.<profile>.results.<dataset>` holds aggregate counts.
Missing counters are zero. Sum counts across datasets before computing ratios.
The four profiles process the same documents, so keep their denominators separate.
The report excludes document IDs, source strings, offsets, examples and raw
model output. It records the evaluated source revision, selection hashes,
runtime versions and model metadata.

- **Detection.** The scorer runs the default profile with conflicts disabled,
  then applies the default conflict resolver to the candidates. It reuses
  [Metrics](../../tooling/obscura/eval/metrics.ex) to match supported annotations
  one-to-one in three passes. Exact type and byte range wins, followed by
  same-type overlap (`offset_mismatch`), then other-type overlap
  (`wrong_entity`). Each pass uses the first remaining match in input order.
  Remaining gold counts as `missed`. Labels outside the default request count
  as `unsupported`. The `predicted_as` table breaks down wrong types.
- **Precision.** Divide exact matches by all `predictions` for strict precision.
  The residual `unmatched_predictions` are false positives under the repository's
  compatibility metric. They split into predictions overlapping some annotation
  (including unsupported labels) and predictions with no annotated overlap.
  Neither group establishes that the text was safe to disclose.
- **Redaction.** As in default `Obscura.redact/2`, all pre-conflict candidates
  go to the anonymizer. The scorer intersects actual replacement ranges with
  each annotation in source UTF-8 bytes. A span can be fully covered, partially
  covered or entirely exposed regardless of which entity triggered replacement.
  Masking and custom operators are outside this protocol.
- **Byte counts.** Document totals use unions of half-open intervals. Each
  annotated byte either survived (`uncovered_bytes`) or was replaced.
  `replaced_bytes_outside_annotations` measures possible excess replacement,
  including separators and unlabeled PII. Per-entity `uncovered_span_bytes`
  count each annotation independently and can overlap. Never add these to
  estimate unique bytes.

### Diagnostic evidence

Each annotation has one detection outcome and one coverage state. The following
signals can overlap. They flag cases for review and do not prove the cause of
every miss.

| Evidence | Interpretation |
| --- | --- |
| `conflict_filtered` | An exact candidate disappeared during default conflict resolution. |
| `threshold_sensitive` | For Balanced and Accurate, a missing exact person, organization or location candidate appeared when the primary NER score floors were set to zero. Context requirements and the secondary cascade gate stay active. This probe measures potential recovery before conflicts and does not measure the precision cost of lowering thresholds. |
| `validator_rejected` | The annotated card or supported-country IBAN has candidate syntax but fails the production validator when checked in isolation. The recognizer may never have proposed the span in context. |
| `mapped_cvv`, `mapped_swift_bic`, `mapped_time` | The dataset maps a more specific source label into credit card, IBAN or date/time. |
| `repeated_range`, `edge_whitespace` | Multiple annotations share a range or a label includes leading or trailing whitespace. Review the annotations before changing recognition. |

For partially covered or exposed addresses, dates, phones and cards, `gap_shapes`
groups the full annotated value into a single coarse format. For example, a
digits-only address annotation can be one component of a larger address.
