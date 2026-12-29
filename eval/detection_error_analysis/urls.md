# URL coverage

We compared the shared URL recognizer with PR #47 at `ac696ea`. Each
stable profile processed the same 2,648 synthetic documents. All 165 URL
annotations come from the Nemotron selection. The precision denominator
includes every URL prediction on all three selections.

## Detection and redaction

**All four profiles fully redacted all 165 annotated URLs.** Exact matches
rose from 38 to 164, increasing strict recall from 23.03% to 99.39%.
Strict scoring requires both the expected label and exact source byte
offsets. Full redaction requires every annotated byte to be replaced.

| Profile | Fully covered URLs | Uncovered URL bytes | Strict URL precision | Strict URL F1 |
| --- | ---: | ---: | ---: | ---: |
| Fast | 105 → 165 | 1,432 → 0 | 24.84% → 84.10% | 23.90% → 91.11% |
| Efficient | 106 → 165 | 1,373 → 0 | 24.84% → 84.10% | 23.90% → 91.11% |
| Balanced | 105 → 165 | 1,432 → 0 | 23.75% → 81.19% | 23.38% → 89.37% |
| Accurate | 105 → 165 | 1,432 → 0 | 23.75% → 81.19% | 23.38% → 89.37% |

Fast originally left parts of 60 links visible. The 36 links with
explicit ports split evenly between domain and IPv4 hosts. Another 16
HTTPS links ended before a sentence period and eight used FTP. Paths
accounted for 950 of the 1,432 uncovered bytes. The new rules also
excluded punctuation or Markdown from 66 previously overlong matches.
One prediction still extends 26 bytes beyond its annotation into a
continuing path. Redaction keeps the entire path protected.

Fast and Efficient returned 195 URL predictions each, up from 153.
Balanced and Accurate returned 202 each, up from 160. The extra 42
predictions matched annotations previously paired with a domain (24)
or an IP address (18). The underlying domain and IP prediction counts
stayed unchanged. The one-to-one scorer now counts those components as
overlapping unmatched predictions. The 30 or 37 URL predictions in
Synth V2 still overlap annotations of other types.

## Effect on all labels

| Profile | Overall strict precision | Fully covered spans | Documents with a gap | Bytes replaced outside annotations |
| --- | ---: | ---: | ---: | ---: |
| Fast | 82.35% → 84.67% | 3,495 → 3,555 | 1,700 → 1,700 | 590 → 520 |
| Efficient | 69.74% → 71.29% | 5,338 → 5,397 | 1,335 → 1,335 | 2,183 → 2,113 |
| Balanced | 77.06% → 78.54% | 5,572 → 5,632 | 1,217 → 1,216 | 2,586 → 2,516 |
| Accurate | 76.95% → 78.42% | 5,591 → 5,651 | 1,214 → 1,213 | 2,586 → 2,516 |

Overall precision uses the default 14-label request. Coverage includes all
8,933 annotations. Results for people, street addresses and phones stayed
unchanged. Most documents with URL gaps also had gaps in other entities.

URL matches changed in 114 documents. For each one we compared the union
of source positions replaced by `Obscura.redact/2` on both revisions.
No previously protected annotated byte became visible. Each profile
protected 1,373 or 1,432 additional annotated bytes and spared 70 bytes
outside annotations.

The public redaction evaluation agreed with the detection benchmark on
per-entity coverage, documents with gaps and replacement bytes across all
12 combinations of profiles and datasets. In the separate eight-label
precision check, every profile gained 126 exact matches from 42 additional
predictions. Precision rose from 84.30% to 88.48% for Fast, 65.56% to
67.76% for Efficient, 76.38% to 78.66% for Balanced and 76.21% to 78.47%
for Accurate.

To reproduce the aggregate counts, run both commands in the
[benchmark instructions](README.md#reproduce) on both revisions.
To check individual bytes, compare the union of replacement ranges for
each document with the annotated source ranges.

## Privacy checks

All 3,224 operator cases and 1,408 generated holdout cases passed. The
[independent check](../independent_privacy/README.md) covered 512 documents
with 4,619 annotations. All 256 operator probes passed. No previously
protected annotated byte became visible against either historical
reference. Each profile matched PR #47 on full, partial and exposed span
counts and bytes replaced outside annotations.

The independent check showed no coverage gain. The 165 fully redacted URLs
in the development benchmark reflect the formats in a single synthetic
selection. The [URL rules](../../docs/recognizers.md#urls) describe the
supported hosts, schemes and punctuation conventions.

## Latency

We timed end-to-end redaction on Apple Silicon with one caller using the
same 192 documents. Each cell compares PR #47 with this change using the
median of eight runs per revision for Fast and Efficient and four for
Balanced and Accurate. We alternated which revision ran first. Fast
processed 7,680 requests per run, Efficient processed 960 and each GPU
profile processed 192. Balanced and Accurate used Emily without fallback.

| Profile | p50 before → after | p95 before → after | p95 change |
| --- | ---: | ---: | ---: |
| Fast | 118.5 → 118.5 µs | 520 → 528.5 µs | +1.63% |
| Efficient | 407.5 → 410.5 µs | 1,998.5 → 2,011.5 µs | +0.65% |
| Balanced | 20.55 → 20.27 ms | 27.28 → 26.08 ms | −4.38% |
| Accurate | 40.08 → 39.95 ms | 53.94 → 54.35 ms | +0.76% |

Fast p95 increased in seven of eight pairs. Efficient p95 rose 4.24% in
the first four pairs, prompting a second round for both CPU profiles.
The increase fell to 0.65% across all eight pairs. GPU timings varied
more between runs than between revisions. These numbers describe this
local workload.

To repeat the comparison, run
`mix run eval/redaction_coverage/performance.exs PROFILE 1 OUTPUT` for
each stable profile on both revisions using the same offline setup.
