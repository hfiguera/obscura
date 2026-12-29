# Generalization and v0.3.0 release audit

**Hold v0.3.0.** Main improved mapped precision, recall and the number
of fully protected annotations for all four profiles on both fresh
samples. It also exposed previously protected bytes in five distinct
documents. The [frozen criteria](PROTOCOL.md) disallow even one such
loss. Both hybrids exceeded the excess replacement allowance on Gretel.

We froze the protocol and input digest in `550a4bf` before inference.
We compared v0.2.0 (`95c0290`) with main after PR #54 (`9eba24a`) using
their locked dependencies. There were no changes to recognizers or
model thresholds. See the [aggregate scores](results.json) and
[reproduction instructions](REPRODUCE.md).

## Do the improvements transfer?

The direction transferred to both sources. The size depended heavily on
the source. Hybrid recall rose **30.03 percentage points on Gretel** and
**0.57 points on Urchade**. Dates and times account for 1,546 of 1,611
additional exact hybrid matches on Gretel and all 13 on Urchade. The tag
did not request dates by default on the hybrids.

On main, all four profiles exactly matched 1,546 of 1,630 date/time
annotations on Gretel and 13 of 344 on Urchade. Urchade joins tokens
with spaces, which can separate punctuation from adjacent words and
digits. The two sources also differ in annotation and label mix. The
comparison cannot isolate how much each difference matters.

Both samples use synthetic documents. We excluded the original 1,024
release documents and checked for normalized overlap with 13,344 earlier
inputs. New documents can still share templates with prior examples.
These results do not establish performance on production text.

## External samples

Each arrow runs from v0.2.0 to main. Precision and recall require an
exact label and byte range for one of eight mapped types. Full coverage
includes all annotations, including unmapped types. Gains and losses
count distinct source bytes per document. A single partially exposed
annotation can contribute to either count.

### Gretel

2,048 documents, 5,365 mapped and 8,291 total annotations, 443,740 input bytes.

| Profile | Precision | Recall | Fully protected | Bytes gained | Bytes lost | Outside bytes | Growth |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 85.54 → 86.02% | 51.37 → 56.76% | 2,840 → 3,152 | 4,579 | 6 | 4,746 → 5,486 | +0.167 pp |
| Efficient | 68.03 → 69.31% | 67.31 → 72.62% | 3,934 → 4,257 | 4,449 | 6 | 7,711 → 8,487 | +0.175 pp |
| Balanced | 70.11 → 75.71% | 42.20 → 72.23% | 2,415 → 4,084 | 19,901 | 34 | 3,193 → 7,836 | +1.046 pp |
| Accurate | 70.11 → 75.71% | 42.20 → 72.23% | 2,415 → 4,084 | 19,901 | 34 | 3,193 → 7,836 | +1.046 pp |

Both hybrids replaced 4,643 additional bytes outside annotations.
One percentage point allows 4,437 whole bytes, leaving **206 bytes
over budget** per hybrid. The [outside-byte diagnostic](../release_candidate/excess.py)
found 4,665 additions and 22 removals. Of the additions, 2,945 fell under
date/time predictions and 753 under street predictions. These ranges
can include correctly recognized but unlabeled values. Review annotation
completeness before narrowing any rule.

### Urchade

512 documents, 2,297 mapped and 4,276 total annotations, 288,005 input bytes.

| Profile | Precision | Recall | Fully protected | Bytes gained | Bytes lost | Outside bytes | Growth |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 33.47 → 34.18% | 3.44 → 3.53% | 134 → 138 | 187 | 0 | 232 → 276 | +0.015 pp |
| Efficient | 17.09 → 17.14% | 28.47 → 28.56% | 1,092 → 1,097 | 114 | 0 | 31,948 → 32,207 | +0.090 pp |
| Balanced | 36.90 → 37.06% | 31.21 → 31.78% | 902 → 915 | 406 | 55 | 6,230 → 6,292 | +0.022 pp |
| Accurate | 36.88 → 37.04% | 31.21 → 31.78% | 902 → 915 | 406 | 55 | 6,242 → 6,304 | +0.022 pp |

Fast and Efficient passed the relative checks on this source. Absolute
coverage remains low. Even Efficient fully covered only 1,097 of 4,276
annotations and replaced 32,207 bytes outside labels. Unmapped types
accounted for 1,979 annotations across the sample.

## Loss investigation after scoring

The same failures recur across profiles. Counting each document once
gives three Gretel and two Urchade documents. The diagnostic trials below
used the existing public API and did not contribute to the frozen scores.

- **IPv4 boundary.** Fast and Efficient lost six bytes of one nine-byte
  Gretel IPv4 address immediately before a period. The tag had covered
  those six bytes as a date. Neither revision's IPv4 pattern accepts a
  following dot. Replacing only the sentence period with a space in a
  local copy produced exact IP detection and complete replacement in
  both profiles.
- **Hybrid context.** Both hybrids lost the same 13 and 21 location
  bytes on Gretel. On Urchade they lost 27 bytes of a location and
  28 of an organization mapped to `other`. In all four documents the
  tag covered the lost bytes with location predictions. Repeating analysis
  and redaction with only `context_match: :substring` on main reproduced
  the original location spans and recovered all 89 bytes per hybrid.
  This implicates the context policy. Broad substring matching can also
  admit unrelated contexts and an organization should not automatically
  authorize a location operator.

## Paired probes and negative controls

Each row has 16 paired cases per profile. Counts show how often **both**
versions of a marked value received complete byte coverage. Each profile
had the same totals. No paired input lost a byte protected by the tag.

| Paired change | Tag → main | Interpretation on main |
| --- | ---: | --- |
| English to Spanish heading | 16 → 16 | Names stayed covered. The Spanish label was also redacted. |
| Markdown to plain label | 16 → 16 | Names stayed covered. Plain labels lost formatting. |
| LF to CRLF | 16 → 16 | Exact email recognition in both layouts. |
| Added byline suffix | 16 → 16 | Exact person recognition in both layouts. |
| English to Spanish postal cue | 0 → 0 | English left only a space. No Spanish variant received full coverage. |
| Spaces to hyphens in international numbers | 4 → 4 | Eight additional numbers were protected only with spaces. |
| Bare to Markdown URL | 0 → 16 | All 32 links received exact detection and full coverage. |
| Month-first to day-first date | 0 → 0 | All month-first spans were complete. Day-first left the weekday and separator visible. |

The paired success rate can hide important differences. In the Spanish
postal cases, Fast and both hybrids left all 16 street values exposed.
Efficient partially covered six and exposed ten. In the phone probes,
all four US examples worked in both formats. The UK and French examples
worked only with spaces, and the Australian examples failed in both.
These are synthetic format checks and do not establish number validity.

All 64 negative controls stayed untouched on main. On the tag Fast and
Efficient each redacted 272 bytes in 16 cases. Both hybrids already
passed. The probes reuse related templates and target particular
failure modes. Their counts are descriptive.

## Development controls

All profiles passed both development checks on 2,648 documents and
8,933 annotations. The [detection error analysis](../detection_error_analysis/README.md)
and [public redaction benchmark](../redaction_coverage/README.md) reproduced
the earlier aggregate results on both revisions. The new external samples
revealed losses that these development comparisons did not.

| Profile | Fixed-label precision | Fully protected | Uncovered bytes | Main default precision / recall |
| --- | ---: | ---: | ---: | ---: |
| Fast | 82.34 → 88.48% | 3,141 → 3,727 | 72,468 → 64,376 | 85.32% / 47.41% |
| Efficient | 64.28 → 67.76% | 4,980 → 5,569 | 52,584 → 45,255 | 72.06% / 62.61% |
| Balanced | 74.88 → 78.66% | 3,845 → 5,804 | 65,690 → 40,937 | 79.11% / 69.79% |
| Accurate | 74.87 → 78.47% | 3,888 → 5,823 | 65,308 → 40,724 | 78.99% / 70.05% |

Default requests changed since the tag. Main supports 7,378 annotations,
up from 6,756 on Fast and Efficient and 5,025 on both hybrids. The
fixed precision request includes URL in place of the release mapping's
date/time label. Use the public redactor for coverage. The tag's
pre-conflict detection diagnostic overstates Efficient's full coverage
by seven annotations.

## Test and privacy results

- A clean main checkout passed `mix ci.base` with spaCy (1,158 checks,
  including 81 properties) and `mix test --warnings-as-errors` without it
  (1,152). The security suite passed at seeds 101, 202 and 303.
- All 17 optional model tests and three real-model smoke evaluations
  passed. All eight new Python tests and nine previous scorer tests passed.
  The original release benchmark script reproduced PR #51's archived JSON
  byte for byte. Both sample runners rejected the other sample's digest.
- The privacy differential found zero regressions across 24,576 cases.
  All 11,008 callback isolation cases, 3,224 operator cases and 1,408
  generated privacy cases passed.
- The earlier independent check recorded zero newly exposed bytes in
  its separate 512 documents against both historical references. All 256
  operator probes passed. This check uses different references and
  documents from the new Urchade comparison.

An additional CI run with the audit files during concurrent model work
failed `PreparerTest` at seed 506294. The preparer had finished when the
test expected a timeout. After the model jobs exited, both the full suite
with that seed and a separate `mix ci.base` run passed all 1,158 checks.
No timeout or test changed. ExDoc still warns about the existing hidden
`CoverageSpan.t()` type.

## Latency

We measured four alternating pairs per profile on an Apple M4 Max with
six BEAM schedulers, one caller and no competing model jobs. Each process
warmed up on 32 inputs before measuring the same 192-document workload.
Fast processed 7,680 requests per run, Efficient 960, and each Emily GPU
profile 192. These are medians across runs. See the [control results](controls.json)
for per-run latencies, runtime metadata and memory figures.

| Profile | p50 (ms) | p95 (ms) | p95 change | Requests/s | Peak RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 0.1095 → 0.1135 | 0.4985 → 0.5305 | +6.42% | 5,534.73 → 5,278.44 | 125.76 → 130.33 |
| Efficient | 0.4035 → 0.3945 | 1.871 → 1.957 | +4.60% | 1,561.11 → 1,555.99 | 122.52 → 126.64 |
| Balanced | 20.9785 → 17.04 | 22.454 → 18.618 | −17.08% | 47.20 → 57.95 | 1,584.57 → 1,549.80 |
| Accurate | 40.981 → 34.207 | 43.775 → 39.5665 | −9.61% | 28.46 → 32.85 | 2,959.62 → 2,967.62 |

No profile crossed the 10% review threshold. Fast p95 increased in all
four pairs. Both GPU profiles had lower p95 in all four pairs. These
are local measurements with four samples per revision.

## Recommended follow-ups

1. **PR #56.** Handle a sentence-ending period after a valid IPv4
   address. Test dotted identifiers, extra octets, punctuation, invalid
   octets and all four profiles. Require complete IP coverage without
   relying on date detection.
2. **Hybrid coverage.** Investigate bounded location evidence and safe
   coverage for ambiguous entities. Keep whole-word matching and verify
   operator isolation, especially when a model assigns the wrong type.
3. **Excess replacement.** Review unlabeled date and street predictions
   on separate development examples. Keep the one-point budget and
   protect recall. Test punctuation-separated inputs, multilingual
   postal cues and international phone formats as distinct cases.
4. **Release decision.** Treat these samples as regression evidence
   from now on. Repeat the frozen criteria on new documents before
   shipping v0.3.0. These controls do not replace the
   [authoritative benchmark process](../../docs/benchmark-status.md).
