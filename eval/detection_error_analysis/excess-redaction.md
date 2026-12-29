# Excess redaction in contact blocks

## Diagnosis

On the [PR #51 release replay](../release_candidate/README.md), both
hybrids replaced 3,821 bytes outside annotations after PR #53. The
v0.2.0 tag replaced 1,536. The one percentage point allowance permits
2,243 additional whole bytes in 224,387 bytes of input, so the maximum
is 3,779 per hybrid.

We compared the union of actual replacement ranges in each document.
Relative to the tag, 2,289 new outside bytes appeared and four previously
replaced outside bytes became visible. Counting each new byte once gave
1,600 under date/time predictions, 522 under streets, 58 under people,
51 under titles, 44 under locations and 14 outside any final prediction.
These are intersections, so they cannot establish which rule caused a
replacement. Many dates without labels are calendar-valid.

We investigated the shared deterministic street rules on a separate
development set. The legacy contact template treats a line starting with
a digit as a potential contact number after a name, company and address.
A numbered list or table can satisfy that same condition. The fallback
then protects everything from line three up to that line, including form
labels. Removing the fallback would lose coverage for values without
independent detections.

## What changed

In an ambiguous contact block, the [postal recognizer](../../docs/recognizers.md#conflict-resolution)
preserves recognized Markdown labels and formatting. Unknown keys, values
and intervening text stay protected. The resulting ranges remain mixed,
so splitting the block never authorizes a street callback, visible mask
suffix or reversible token. Independent detections retain their operators.
The change applies to all four profiles. Date/time rules and model
thresholds are unchanged.

## Development evidence

We ran Fast on the 5,000 documents in the Gretel validation partition,
using [the release mapping](../release_candidate/prepare.py) to retain
unmapped annotations for coverage. We excluded 31 documents that could
not be aligned. For each of the other 4,969 we compared source byte ranges
from the public redactor on PR #53 (`31c9a8e`) and this change (`e96db2d`).

| Metric | PR #53 | This change |
| --- | ---: | ---: |
| Bytes replaced outside annotations | 14,061 | 13,615 |
| Of those, bytes within contact block ranges | 2,513 | 2,067 |
| Annotated bytes protected | 112,281 | 112,281 |
| Fully protected annotations | 7,618 | 7,618 |
| Default street predictions | 307 | 323 |

Thirteen documents changed. The branch recovered 446 outside bytes
without exposing any previously protected annotated byte. One broad
mixed match can become several narrower mixed street results. There
were 16 additional street predictions and no change in exact matches.
Keep this tradeoff in mind for applications that count detections.

To repeat the development comparison, run `annotate(row)` on the pinned
[validation data](../efficient/prepare_accuracy.py), skip unalignable rows,
and use default Fast analysis and redaction. Intersect outside replacement
bytes with the union of pre-conflict `:contact_org_block` spans and their
coverage ranges. Keep all per-document data local.

## Release sample replay

**All four profiles passed the four replay checks.** Each hybrid went
from 42 bytes over budget to 45 bytes under. The candidate replaced
2,198 more outside bytes per hybrid than v0.2.0, or 0.980% of input.
The gain comes from only four documents on a previously used sample.
Repeat the release assessment on new, independent data before shipping
v0.3.0.

We reran v0.2.0 (`95c0290`), PR #53 and the optimized recognizer
(`c54eb16`) on the same 1,024 documents. Both baselines reproduced the
prior aggregate results. Balanced and Accurate used Emily GPU with
fallback disabled.

| Profile | Outside bytes before → after | Precision | Recall | Full / partial / exposed |
| --- | ---: | ---: | ---: | ---: |
| Fast | 2,840 → 2,753 | 85.58% | 56.46% | 1,554 / 99 / 2,474 |
| Efficient | 4,131 → 4,044 | 68.48% | 72.16% | 2,109 / 300 / 1,718 |
| Balanced | 3,821 → 3,734 | 74.56% | 71.75% | 2,032 / 281 / 1,814 |
| Accurate | 3,821 → 3,734 | 74.56% | 71.75% | 2,032 / 281 / 1,814 |

Each profile recovered 87 outside bytes relative to PR #53 and added
none. The 87 bytes consisted of 40 asterisks, 10 colons, 14 whitespace
bytes and 23 letters in recognized labels. No previously protected
annotated byte became visible against either baseline. Both hybrids
still protect 9,153 additional annotated bytes relative to the tag.

The precision and recall columns use the release mapping of 2,680
annotations. The coverage columns include all 4,127. All three measures
held steady relative to PR #53. Every non-street prediction kept the
same label and offsets. Street predictions increased from 42 to 53 per
profile because ambiguous values and unknown keys are now isolated.
The release mapping excludes street predictions from strict scoring,
so unchanged mapped precision does not measure the cost of that split.

### Reproduce

Follow the [sample preparation instructions](../release_candidate/README.md#reproduce).
Run the same `eval/release_candidate/run.exs` in each checkout and save
the local runs as `tag.json`, `main.json` and `candidate.json`. Verify
their revision IDs against the commits above. Run the following from
the repository root using the sample directory as `$work`.

```sh
python3 -B eval/release_candidate/test_excess.py
for ref in tag main; do
  python3 -B eval/release_candidate/excess.py "$work/sample.json" \
    "$work/$ref.json" "$work/candidate.json" > "$work/vs-$ref.json"
done
```

The [replay diagnostic](../release_candidate/excess.py) uses the frozen
sample digest and existing scorer. For each document, it excludes all
annotated bytes before comparing replacement ranges. It groups added
bytes by the new predictions and removed bytes by the previous ones.
Bytes under several distinct labels or no final prediction get their
own bins. It reports the original gate results without changing the
pinned release evaluation. Inspect each profile's `checks` in the output.

## Validation

Three property tests cover list headings, exact UTF-8 byte offsets,
line endings, unknown keys and isolation from callbacks, vaults and
partial masks. Examples exercise email overrides, unformatted addresses,
unsupported markup and bounds. All three properties and one example
failed on PR #53 at seed 54. All five pass here.

- Clean `mix ci.base` with spaCy passed 1,158 checks, including 81
  properties. Without spaCy, `mix test --warnings-as-errors` passed
  1,152. ExDoc still reports the existing hidden `CoverageSpan.t()` warning.
- All 17 optional model tests and three real-model smoke evaluations
  passed, as did six original scorer tests and three partition tests.
- The privacy differential check found zero regressions in 24,576 cases.
  All 11,008 callback isolation cases, 3,224 operator cases and 1,408
  generated privacy cases passed.
- The [independent privacy check](../independent_privacy/README.md)
  found no newly exposed annotated bytes against either reference in
  512 documents. All 256 probes passed.

The [detection error analysis](README.md#reproduce) and the separate
[redaction and precision benchmark](../redaction_coverage/README.md)
reproduced PR #53's aggregate results for all 12 combinations of
profile and dataset. The three datasets contain 2,648 documents, 7,378
supported annotations and 8,933 total annotations per profile.

| Profile | Default precision | Default recall | Eight-label precision | Fully protected | Uncovered bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 85.32% | 47.41% | 88.48% | 3,727 | 64,376 |
| Efficient | 72.06% | 62.61% | 67.76% | 5,569 | 45,255 |
| Balanced | 79.11% | 69.79% | 78.66% | 5,804 | 40,937 |
| Accurate | 78.99% | 70.05% | 78.47% | 5,823 | 40,724 |

## Performance investigation

The first implementation (`e96db2d`) ran the Markdown parser on plain
mixed contact blocks. Fast median p95 rose from 527 to 595 µs (+12.9%).
Switching the anchored match to a single regex lookup or reverting the
CRLF lookahead alone did not resolve this. Checking for the required
`**` marker before parsing brought p95 to 540–543 µs in three isolated
runs. Accurate also crossed the review threshold in the initial series
(+10.82% p95), although its median p50 fell 2.08%.

We repeated the suite, differential checks and timings on `c54eb16`.
The model tests, privacy benchmarks and public benchmark tables above
use `e96db2d`. We compared the complete address recognizer output before
and after the shortcut using deterministic serialization. Results matched
on all 9,184 inputs across development, public benchmarks, release replay
and independent privacy. We also reran the release replay on all four
profiles. Every prediction and replacement range matched the first
implementation.

## Latency

We alternated PR #53 and the candidate in eight pairs per profile on an
Apple M4 Max with six BEAM schedulers. Each run used one caller, 32 warm-up
inputs and the same 192 documents. Fast processed 7,680 requests per run,
Efficient 960 and each Emily GPU profile 192. The table reports medians
across runs, with changes calculated before rounding.

| Profile | p50 | Change | p95 | Change | Requests/s | Peak RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 114 → 116 µs | +1.75% | 525.5 → 539.5 µs | +2.66% | 5,268.79 → 5,175.38 | 132.6 → 125.7 |
| Efficient | 410.5 → 406.5 µs | −0.97% | 2023 → 2012.5 µs | −0.52% | 1,506.85 → 1,522.83 | 123.6 → 118.8 |
| Balanced | 20.811 → 20.644 ms | −0.80% | 26.300 → 25.771 ms | −2.01% | 46.85 → 47.73 | 1,550.1 → 1,552.2 |
| Accurate | 55.197 → 54.697 ms | −0.91% | 89.950 → 89.734 ms | −0.24% | 19.25 → 19.04 | 2,949.9 → 2,950.3 |

No final median p95 rose by more than 10%. Fast p95 rose in all eight
pairs. Balanced p95 rose in six pairs despite the lower median. Accurate
ranged from 65.72 to 108.31 ms on main and 72.06 to 113.39 ms here.
The lower GPU medians do not establish a speedup. Both GPU baselines
shifted between series, so compare revisions within the same series.

Peak RSS covers the BEAM process. Efficient's median peak worker RSS
rose from 88.1 to 89.7 MiB. Median peak GPU allocation stayed within
0.1 MiB of main at 1,482.1 MiB for Balanced and 2,833.1 MiB for Accurate.

To repeat, run
`mix run eval/redaction_coverage/performance.exs PROFILE 1 OUTPUT`
with the same offline caches in each checkout. Alternate which revision
runs first and keep other model workloads idle.
