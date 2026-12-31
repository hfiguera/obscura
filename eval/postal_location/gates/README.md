# Postal scan optimization

This comparison uses three builds from the same session. The release is
v0.5.1 (`15c957f`). Original is the postal branch before optimization
(`29bc5cf`). Optimized includes the shared gates and ambiguity checks.
The [previous report](../README.md) describes the original postal changes.

## What changed

- Address and Location share the case-folded search copy, the numbered-street
  check and eligibility for multiline unit blocks. A compiled search for field
  keys or “code” precedes structured-field parsing. ZIP and PO box rules run
  independently. Captures always refer to the original source bytes.
- A title, greeting or delivery instruction after a street is weaker evidence
  than a postal code. Without the code, skip that locality guess while keeping
  a verified street. Status filtering applies to State and Location fields.
  Explicit city fields keep names such as “Remote”. Ambiguous strings can
  still denote real places. These rules favor precision in those contexts.
- Efficient skips location-context checks when adjacent bytes cannot begin or
  end a supported postal layout. Multibyte spaces, compact postcodes and the
  maximum permitted gap are covered by tests. No extra inference is required.

## Protocol

The four frozen datasets contain 648 Generated Large, 1,500 Synth v2,
500 Nemotron and 5,000 Gretel documents. Both profiles use all 14 entities,
default resolution and deterministic phone detection. Exact F1 uses 20,417
supported annotations and requires type and both UTF-8 byte offsets.
Coverage uses the union of actual replacement ranges over all 21,972
annotations. A label is fully covered if the union includes every source byte.
The scorer compares old and new ranges document by document, including
outside bytes, and checks both earlier builds against their recorded metrics.

Single caller on Apple M4 Max, OTP 29.2.1, Elixir 1.20.5, six schedulers,
offline spaCy CPU. Each timed job uses a fresh VM, 60 warmup documents per
dataset and profile, no telemetry, and no result text. All six permutations
of the three builds were run for end-to-end redaction. Analysis used three
rotations and the existing shared-scanning runner, which retains results for
verification. Timings are medians of per-run means or p95s in µs per document.
Pooled numbers include each document once per run. Positive deltas mean
longer latency. Small differences can be run noise.

## Redaction latency

| Profile | Dataset | 0.5.1 | Original | Optimized | vs original | vs 0.5.1 | p95, original → optimized |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 81.1 | 97.6 | 97.3 | −0.3% | +19.9% | 209.7 → 212.7 |
| Fast | Synth v2 | 65.9 | 69.2 | 67.2 | −2.9% | +2.1% | 130.6 → 129.0 |
| Fast | Nemotron | 341.6 | 368.4 | 350.9 | −4.7% | +2.7% | 849.5 → 789.8 |
| Fast | Gretel | 166.1 | 177.6 | 166.9 | −6.0% | +0.4% | 566.1 → 555.9 |
| Fast | Pooled | 151.8 | 162.0 | 153.5 | −5.3% | +1.1% | 530.9 → 510.4 |
| Efficient | Generated Large | 326.2 | 328.1 | 333.9 | +1.8% | +2.4% | 572.0 → 585.9 |
| Efficient | Synth v2 | 311.1 | 324.6 | 328.7 | +1.2% | +5.7% | 621.1 → 618.9 |
| Efficient | Nemotron | 1,701.6 | 1,728.8 | 1,737.4 | +0.5% | +2.1% | 3,928.5 → 3,824.3 |
| Efficient | Gretel | 594.9 | 609.6 | 597.3 | −2.0% | +0.4% | 1,148.2 → 1,118.2 |
| Efficient | Pooled | 591.8 | 604.4 | 598.9 | −0.9% | +1.2% | 1,385.5 → 1,369.2 |

Fast recovered 83% of the pooled mean latency added by the original
branch. Generated Large remains an outlier. Efficient recovered 44% of
its smaller latency increase. Its pooled improvement comes from Gretel,
which represents 5,000 of 7,648 documents. The other three Efficient
means increased slightly. Do not assume an improvement on every workload.

## Detection and coverage

All ordered predictions and replacement ranges were unchanged between
the two postal builds on **every document**. The digest of the complete
analysis result also matched in every case. The 320 existing name controls
were unchanged. No previously covered annotated byte or exact match was
lost relative to either baseline.

| Metric | Fast 0.5.1 | Fast both postal builds | Efficient 0.5.1 | Efficient both postal builds |
| --- | ---: | ---: | ---: | ---: |
| Supported F1 | 67.01% | 66.97% | 69.84% | 69.78% |
| Location F1 | 21.98% | 24.08% | 37.77% | 38.09% |
| Exact locations | 381 | 434 | 1,080 | 1,097 |
| Fully covered locations | 437 | 494 | 1,298 | 1,327 |
| All fully covered labels | 11,876 | 11,950 | 15,746 | 15,800 |
| Annotated byte coverage | 53.07% | 53.68% | 74.31% | 74.58% |

The ambiguity filters did not improve precision on the four datasets. The
original increase in replacement outside annotations persists at 312 Fast
bytes and 202 Efficient bytes compared to the release. The postal changes
retain the small overall F1 regression against 0.5.1.

## Additional checks

The [ambiguity controls](controls.exs) were written to exercise the rules.
They are not independent evidence of generalization. For both profiles the
original branch tagged all 12 non-place targets as locations. The optimized
build tagged none and retained all 12 genuine location matches. One negative
target was still redacted by both profiles. “Dr. Casey” is a title and person.
The release tagged none of the 12 negative targets as locations and exactly
matched 0 positive targets with Fast and 8 with Efficient.

The separate Efficient [callback comparison](../readers.exs) returned
the same trace digest as the release and original branch. The pre-existing
limitation remains. Of 688 cases, 117 differed from Fast expectations,
including 104 with unexpected values. This is separate from the replacement
coverage comparison.

## Analysis timing sensitivity

The original analysis runner retains results for hashing. Because the
Efficient trend differed from redaction, we repeated the three rotations
with a caller retaining only durations. Both measurements time
`Obscura.analyze/2`. These observations do not establish the underlying
cause of the difference.

| Profile | Caller retains | 0.5.1 | Original | Optimized | vs original |
| --- | --- | ---: | ---: | ---: | ---: |
| Fast | All results | 160.0 | 170.6 | 159.1 | −6.7% |
| Fast | Durations only | 153.2 | 165.3 | 153.5 | −7.1% |
| Efficient | All results | 647.8 | 614.2 | 652.0 | +6.2% |
| Efficient | Durations only | 602.2 | 611.8 | 599.1 | −2.1% |

Use the latency corresponding to the application. The slowest relative
redaction result, Fast on Generated Large, was within 0.2% of the release
for analysis with durations only. Profiling the full redaction path on
that workload would be the next step.

## Reproduction

Use the [original setup](../README.md#reproduction) with three clean, compiled
checkouts. Set RELEASE to `15c957f`, ORIGINAL to `29bc5cf` and OPTIMIZED to
`4c926c5`. Each variable should hold the path of its checkout. Set WORK to a
new private directory, and run this from the checkout containing the report.

```sh
export MIX_ENV=test ERL_FLAGS="+S 6:6"
python3 eval/postal_location/gates/compare_scans.py \
  "$RELEASE" "$ORIGINAL" "$OPTIMIZED" "$WORK" > results.json
runner="$PWD/eval/postal_location/readers.exs"
(cd "$OPTIMIZED" && mix run --no-compile "$runner")
```

The scorer checks input digests, annotations, earlier accuracy results and
agreement between the accuracy replay and the timed analysis predictions.
Use `--score-only` to rescore a completed run. Keep the private directory
local. Only [aggregate results](results.json) belong in version control.
The optimized library passed `mix ci.base` with 1,352 tests, properties and
doctests, 24,576 Fast differential cases and 11,008 Fast callback checks.
