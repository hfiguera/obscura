# Postal scanning in fresh and reused workers

Compared v0.5.1 (`15c957f`), the branch before this change (`bc98e56`),
and the [optimized implementation](../../../lib/obscura/recognizer/postal.ex)
(`e8b77f1`). The [previous experiment](../gates/README.md) used a caller
that held the entire input batch.

## Implementation

1. Address and Location keep ordered rule tables. Each recognizer dispatches
   selected rules through one function, avoiding a list of closures per document.
2. The shared record holds flags and matched static keys. The folded search
   binary is temporary, and source byte ranges always come from the original.
3. One literal search selects address, location, component and layout candidates.
   Overlapping literals and shorter prefixes survive the search. The street
   number and line-break checks are shared, and inline and place fields are
   parsed only when their required cues are present. The existing regexes
   still decide which values qualify.

## Protocol

All 14 entities, default resolution, deterministic phones, telemetry off,
`include_text: false`, one request in flight. Apple M4 Max, Elixir 1.20.5,
OTP 29.2.1, six schedulers and the prepared offline spaCy CPU runtime.
Each build runs in its own VM for each trial. A disposable worker primes
shared caches and the backend with 60 calls per profile.

- **Cold** measures the first call in a fresh BEAM process for each document.
- **Warm** measures all documents in one worker per dataset and profile after
  60 untimed calls to that worker. The warmup documents are replayed in full.

The same receive loop accepts one text at a time in both modes. The parent
keeps the source data and timing samples. Only the API call is timed, excluding
VM and model startup, process creation and message transfer. Worker order
alternates by trial. Redaction uses all six build orders. Analysis uses three
cyclic orders. Each pooled trial includes every document once, so Gretel
accounts for 5,000 of 7,648 documents.

Values are microseconds per document, using the median of trial means and
the median of trial p95s. Negative deltas mean lower latency. The last column
counts trials in which the new mean beat the branch mean in the same round.
Small differences can reflect run variation. See [aggregate results](results.json)
for individual trial means, p50, p95, entity counts and input hashes.

## Findings

- Fast redaction improved in five of six rounds in each worker mode when
  pooled. On Generated Large it improved over the branch in all six rounds
  in both modes. Warm p95 there rose slightly from 212.8 to 214.4 µs.
- Efficient redaction also improved in five of six rounds in each pooled
  comparison. Its smaller differences are less conclusive. Cold redaction
  on Gretel was effectively flat and cold pooled redaction was 0.3% slower
  than the release.
- Analysis alone showed a mixed result for Efficient. Against the branch
  the pooled cold mean rose 0.6% and the warm mean fell 1.3%. Fast improved
  by 4.1% cold and 2.2% warm. Analysis and redaction are independent runs.

### Redaction in cold workers

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 branch → new | Faster vs branch |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 87.6 | 90.3 | 85.6 | −5.1% | −2.2% | 223.1 → 217.6 | 6/6 |
| Fast | Synth v2 | 73.2 | 76.4 | 72.3 | −5.3% | −1.2% | 142.8 → 135.9 | 5/6 |
| Fast | Nemotron | 351.4 | 362.5 | 350.8 | −3.2% | −0.2% | 772.2 → 754.7 | 5/6 |
| Fast | Gretel | 158.2 | 160.9 | 154.4 | −4.0% | −2.4% | 297.2 → 288.1 | 6/6 |
| Fast | Pooled | 148.6 | 152.2 | 145.6 | −4.3% | −2.0% | 329.2 → 318.4 | 5/6 |
| Efficient | Generated Large | 340.9 | 342.8 | 339.7 | −0.9% | −0.4% | 603.6 → 593.0 | 5/6 |
| Efficient | Synth v2 | 324.7 | 331.8 | 321.3 | −3.2% | −1.1% | 622.9 → 609.0 | 6/6 |
| Efficient | Nemotron | 1,615.1 | 1,671.8 | 1,616.6 | −3.3% | +0.1% | 3,719.4 → 3,545.8 | 5/6 |
| Efficient | Gretel | 620.2 | 625.6 | 625.8 | 0.0% | +0.9% | 1,177.2 → 1,183.6 | 2/6 |
| Efficient | Pooled | 604.3 | 612.5 | 606.4 | −1.0% | +0.3% | 1,393.7 → 1,384.9 | 5/6 |

### Redaction in warm workers

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 branch → new | Faster vs branch |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 85.9 | 87.7 | 85.1 | −2.9% | −0.9% | 212.8 → 214.4 | 6/6 |
| Fast | Synth v2 | 72.8 | 73.7 | 71.1 | −3.6% | −2.3% | 140.3 → 135.2 | 5/6 |
| Fast | Nemotron | 347.0 | 358.9 | 347.8 | −3.1% | +0.2% | 767.5 → 743.6 | 5/6 |
| Fast | Gretel | 155.5 | 159.3 | 152.8 | −4.1% | −1.8% | 295.4 → 286.1 | 5/6 |
| Fast | Pooled | 146.0 | 150.9 | 143.7 | −4.8% | −1.6% | 328.6 → 316.0 | 5/6 |
| Efficient | Generated Large | 333.3 | 337.8 | 332.9 | −1.5% | −0.1% | 594.7 → 591.8 | 5/6 |
| Efficient | Synth v2 | 320.3 | 328.0 | 318.8 | −2.8% | −0.5% | 616.2 → 607.8 | 5/6 |
| Efficient | Nemotron | 1,643.6 | 1,655.8 | 1,618.2 | −2.3% | −1.5% | 3,619.4 → 3,594.5 | 4/6 |
| Efficient | Gretel | 621.5 | 620.8 | 613.2 | −1.2% | −1.3% | 1,162.3 → 1,155.9 | 3/6 |
| Efficient | Pooled | 606.1 | 608.3 | 597.1 | −1.8% | −1.5% | 1,390.0 → 1,363.4 | 5/6 |

### Analysis in cold workers

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 branch → new | Faster vs branch |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 85.2 | 87.5 | 84.4 | −3.6% | −0.9% | 219.3 → 212.5 | 3/3 |
| Fast | Synth v2 | 72.4 | 74.4 | 71.6 | −3.7% | −1.2% | 137.4 → 135.0 | 3/3 |
| Fast | Nemotron | 350.9 | 359.7 | 349.9 | −2.7% | −0.3% | 781.1 → 752.9 | 3/3 |
| Fast | Gretel | 156.5 | 159.7 | 153.4 | −3.9% | −2.0% | 298.7 → 288.3 | 3/3 |
| Fast | Pooled | 146.7 | 150.3 | 144.2 | −4.1% | −1.7% | 330.8 → 319.0 | 3/3 |
| Efficient | Generated Large | 336.6 | 346.6 | 346.1 | −0.1% | +2.8% | 614.2 → 610.2 | 2/3 |
| Efficient | Synth v2 | 320.3 | 321.9 | 320.7 | −0.4% | +0.2% | 610.7 → 613.5 | 2/3 |
| Efficient | Nemotron | 1,630.0 | 1,648.3 | 1,664.6 | +1.0% | +2.1% | 3,610.6 → 3,744.2 | 0/3 |
| Efficient | Gretel | 633.7 | 618.5 | 623.2 | +0.8% | −1.7% | 1,156.2 → 1,171.5 | 2/3 |
| Efficient | Pooled | 614.0 | 607.4 | 610.9 | +0.6% | −0.5% | 1,389.3 → 1,398.0 | 1/3 |

### Analysis in warm workers

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 branch → new | Faster vs branch |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 83.8 | 86.0 | 83.8 | −2.6% | 0.0% | 216.6 → 205.8 | 3/3 |
| Fast | Synth v2 | 71.6 | 73.4 | 70.6 | −3.8% | −1.4% | 139.3 → 134.1 | 3/3 |
| Fast | Nemotron | 344.3 | 355.8 | 342.1 | −3.9% | −0.7% | 762.2 → 748.9 | 3/3 |
| Fast | Gretel | 160.8 | 155.9 | 152.6 | −2.1% | −5.1% | 290.7 → 288.3 | 2/3 |
| Fast | Pooled | 148.8 | 146.5 | 143.4 | −2.2% | −3.6% | 321.3 → 318.1 | 2/3 |
| Efficient | Generated Large | 328.6 | 343.2 | 335.5 | −2.2% | +2.1% | 610.8 → 599.3 | 2/3 |
| Efficient | Synth v2 | 317.5 | 323.5 | 319.7 | −1.2% | +0.7% | 624.9 → 614.7 | 2/3 |
| Efficient | Nemotron | 1,625.1 | 1,629.7 | 1,648.8 | +1.2% | +1.5% | 3,644.4 → 3,578.3 | 1/3 |
| Efficient | Gretel | 614.0 | 624.5 | 611.3 | −2.1% | −0.4% | 1,183.1 → 1,149.3 | 3/3 |
| Efficient | Pooled | 599.0 | 607.9 | 599.7 | −1.3% | +0.1% | 1,381.0 → 1,380.6 | 3/3 |

## Generated Large with the previous caller

The [earlier runner](../redact.exs) holds the rows, including annotations,
and accumulates timings on the worker heap. We isolated Generated Large,
ran six build orders and timed individual redactions after 60 warmups.
Fast improved in every round while Efficient regressed in every round.
The older report's 19.9% Fast overhead was relative to a different 0.5.1
run. The contemporaneous comparison here is 97.3 vs 94.0 µs before this
change, or 3.5%. The earlier gap did not reproduce at the same magnitude.

A separate [GC trace](gc.exs) of the same batch pattern saw no major
collections for Efficient on the branch, while two of three candidate
runs had 160 each. Median GC time across 648 documents went from 6.8 to
23.0 ms. The remaining candidate run had zero major collections. Tracing
can itself affect heap behavior. These observations suggest a contribution
from garbage collection without establishing the cause of the entire gap.
Treat this as a regression risk for callers that keep a batch on their heap.

| Profile | Dataset | 0.5.1 | Branch | New | vs branch | vs 0.5.1 | p95 branch → new | Faster vs branch |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 94.0 | 97.3 | 80.8 | −17.0% | −14.1% | 209.5 → 196.9 | 6/6 |
| Efficient | Generated Large | 329.9 | 330.6 | 354.7 | +7.3% | +7.5% | 585.7 → 616.8 | 0/6 |

## Heap words per document in Fast

OTP `tprof` measured caller heap allocation in a separate untimed pass.
The postal measurement prepares one shared record and runs both recognizers.
The redaction measurement invokes Fast with all 14 entities. Only the outer
call is traced so nested calls contribute to its count. The table divides the
total allocated words by documents. This excludes binary payloads stored
off heap and native model memory. It does not measure peak memory or RSS.

The postal path used 36.4% fewer words than the branch, accounting for
about 514 fewer words per document in the full call. Generated Large saved
about 490 words per document. Heap allocation fell even where wall-clock
latency was close.

| Workload | Dataset | 0.5.1 | Branch | New | vs branch |
| --- | --- | ---: | ---: | ---: | ---: |
| Postal | Generated Large | 1,537 | 1,401 | 912 | −34.9% |
| Postal | Synth v2 | 1,109 | 1,036 | 537 | −48.2% |
| Postal | Nemotron | 3,077 | 2,762 | 2,243 | −18.8% |
| Postal | Gretel | 1,620 | 1,388 | 867 | −37.5% |
| Postal | Pooled | 1,608 | 1,410 | 896 | −36.4% |
| Redact | Generated Large | 9,715 | 9,603 | 9,113 | −5.1% |
| Redact | Synth v2 | 8,924 | 8,873 | 8,373 | −5.6% |
| Redact | Nemotron | 27,334 | 27,073 | 26,554 | −1.9% |
| Redact | Gretel | 14,540 | 14,338 | 13,818 | −3.6% |
| Redact | Pooled | 13,866 | 13,698 | 13,184 | −3.8% |

## Accuracy and coverage

The arrows compare 0.5.1 with the new build. The branch and the new build
have identical results. Exact detection requires the type and both UTF-8
byte offsets, using the 20,417 annotations for supported types. Location
F1 uses 2,975 annotations. Coverage measures the union of actual replacement
ranges over all 21,972 labels, including unsupported types. Extra outside
bytes may be false positives or unlabeled sensitive text.

| Profile | Dataset | Supported F1 % | Location F1 % | Fully covered locations | Fully covered labels | Extra labeled bytes | Extra outside bytes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 68.68 → 69.04 | 69.47 → 70.17 | 223 → 227 | 1132 → 1142 | 115 | 0 |
| Fast | Synth v2 | 63.94 → 63.93 | 53.79 → 53.92 | 156 → 158 | 1372 → 1376 | 154 | 0 |
| Fast | Nemotron | 54.48 → 55.76 | 0.49 → 16.33 | 4 → 37 | 1293 → 1333 | 382 | 0 |
| Fast | Gretel | 69.66 → 69.32 | 0.11 → 1.35 | 54 → 72 | 8079 → 8099 | 1311 | 312 |
| Fast | Pooled | 67.01 → 66.97 | 21.98 → 24.08 | 437 → 494 | 11876 → 11950 | 1962 | 312 |
| Efficient | Generated Large | 72.53 → 72.72 | 71.32 → 71.39 | 308 → 309 | 1475 → 1483 | 73 | 2 |
| Efficient | Synth v2 | 67.94 → 67.95 | 60.69 → 60.86 | 321 → 322 | 1984 → 1992 | 133 | 0 |
| Efficient | Nemotron | 62.75 → 62.99 | 70.11 → 71.13 | 281 → 289 | 2136 → 2154 | 84 | 47 |
| Efficient | Gretel | 71.11 → 70.95 | 15.09 → 15.45 | 388 → 407 | 10151 → 10171 | 582 | 153 |
| Efficient | Pooled | 69.84 → 69.78 | 37.77 → 38.09 | 1298 → 1327 | 15746 → 15800 | 872 | 202 |

Neither profile lost an exact match or a previously covered labeled byte
against either baseline. Compared with 0.5.1, Fast gained 64 exact matches
and Efficient gained 28. The earlier postal expansion also added false
positives against these labels. Precision fell from 82.02% to 81.26% in
Fast and from 68.47% to 68.23% in Efficient, lowering pooled supported F1
slightly. The new scanning changes preserve that tradeoff.

A separate untimed replay compares ordered hashes of the complete analysis
and redaction results across cold and warm workers. The accuracy replay
also compares typed predictions and replacement ranges for every document
and the 320 controls. The 24 targeted postal controls check specific design
cases. These datasets informed earlier development, so the results measure
regressions on familiar inputs. They do not establish generalization.

## Validation

The optimized library passed `mix ci.base` with 1,355 tests, doctests and
properties, 17 excluded, 24,576 Fast differential cases and 11,008 Fast
callback checks. A separate run of the focused postal, shared-scanning and
spaCy tests passed all 111 cases.

The [Efficient reader check](../readers.exs) produced the same callback
trace on all three builds. Of 688 cases, 117 differed from Fast expectations
and 104 had unexpected values. This existing limitation matters for custom
operators that read source values. Identical replacement coverage does
not guarantee the expected callback boundaries.

## Reproduction

Use the [release setup](../../release_governance/rc051/REPRODUCE.md) for
the frozen datasets, Gretel held-out file and offline assets. Compile three
clean checkouts under `MIX_ENV=test`. Set RELEASE to the path of `15c957f`,
BRANCH to `bc98e56`, NEW to `e8b77f1`, and WORK to a fresh private directory.
Run from the checkout containing this report.

```sh
export MIX_ENV=test ERL_FLAGS="+S 6:6"
python3 eval/postal_location/workers/bench_workers.py \
  "$RELEASE" "$BRANCH" "$NEW" "$WORK" > results.json
```

The scorer checks frozen inputs, gold labels, previous aggregate metrics,
per-document predictions and replacement ranges, output hashes for both
worker modes, and complete timing series. Use `--score-only` with the same
checkouts and private directory to repeat scoring. Keep raw data local.
