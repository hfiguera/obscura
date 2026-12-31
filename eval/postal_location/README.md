# Postal and location comparison with v0.5.1

The candidate at `39699f2` finds more locations in both profiles. The extra address fragments
also cost precision. Across all 14 supported types, micro F1 falls slightly.
Treat the changes as an experiment pending review.

## What changed

- Fast and Efficient share one additional scan for a numbered street,
  optional unit, locality and optional region or postal code. It recognizes
  US and Canadian region/code pairs, UK-shaped postcodes and five-digit
  postcodes before a locality. These are shapes, with no deliverability check.
  It keeps the existing inline parser's ownership decisions.
- Explicit fields such as city, country, birthplace, destination and postcode
  require a key at a field boundary and a bounded value. A key followed by an
  unseparated second label is insufficient evidence. Place values begin with
  an uppercase or uncased letter.
- Efficient reuses the same spaCy call. An existing location span can protect
  a nearby house number, street or region/postcode pair. The extra bytes go
  into irreversible replacement coverage. The model match and its callback
  input keep their original bounds.

No place-name list, dataset identifiers, split checks or benchmark-specific
phrases were added. The postal conventions and English field names favor
certain locales. These datasets were studied before implementation and used
for diagnostics. They provide regression evidence, not an independent estimate
of accuracy on new production data.

## Exact detection and coverage

All 7,648 documents, all 14 entities, default conflict resolution, deterministic
phones. Exact requires type and both UTF-8 byte offsets. All-type F1 uses
20,417 supported annotations. Location metrics use 2,975 labels. Coverage
uses actual replacement ranges across every type, including any overlaps.
The full-label and byte counts include all 21,972 annotations, even unsupported
types. Outside bytes can be false positives or missing annotations.

| Profile | Dataset | All F1 % | Location F1 % | Exact locations | Fully covered locations | Extra fully covered labels | Extra annotated bytes | Extra outside bytes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 68.68 → 69.04 | 69.47 → 70.17 | 223 → 227 | 223 → 227 | 10 | 115 | 0 |
| Fast | Synth v2 | 63.94 → 63.93 | 53.79 → 53.92 | 156 → 158 | 156 → 158 | 4 | 154 | 0 |
| Fast | Nemotron | 54.48 → 55.76 | 0.49 → 16.33 | 1 → 36 | 4 → 37 | 40 | 382 | 0 |
| Fast | Gretel | 69.66 → 69.32 | 0.11 → 1.35 | 1 → 13 | 54 → 72 | 20 | 1,311 | 312 |
| Fast | Pooled | 67.01 → 66.97 | 21.98 → 24.08 | 381 → 434 | 437 → 494 | 74 | 1,962 | 312 |
| Efficient | Generated Large | 72.53 → 72.72 | 71.32 → 71.39 | 291 → 292 | 308 → 309 | 8 | 73 | 2 |
| Efficient | Synth v2 | 67.94 → 67.95 | 60.69 → 60.86 | 281 → 283 | 321 → 322 | 8 | 133 | 0 |
| Efficient | Nemotron | 62.75 → 62.99 | 70.11 → 71.13 | 265 → 271 | 281 → 289 | 18 | 84 | 47 |
| Efficient | Gretel | 71.11 → 70.95 | 15.09 → 15.45 | 243 → 251 | 388 → 407 | 20 | 582 | 153 |
| Efficient | Pooled | 69.84 → 69.78 | 37.77 → 38.09 | 1,080 → 1,097 | 1,298 → 1,327 | 54 | 872 | 202 |

Neither profile lost an existing exact hit or a previously protected annotated
byte. Both produced the same results as their respective baseline on the
320 name controls. Fast location precision fell from 77.44% to 69.00% as
recall rose from 12.81% to 14.59%. Efficient location precision moved from
39.36% to 39.39% and recall from 36.30% to 36.87%. The main tradeoff is in
Gretel, where many complete addresses are annotated as a single location.
A correct city inside one of these addresses still counts as an unmatched
prediction. Some extra predictions also fall outside all annotations.

For a diagnostic replay, restore just lib/obscura/recognizer/spacy.ex from
v0.5.1 in a disposable candidate copy, recompile, and rerun the Efficient
accuracy pass. Adding the model anchors changed zero resolved prediction
triples, protected 141 additional annotated bytes and fully covered 19 more
labels. It also replaced 78 extra outside bytes. Those changes are included
in the main comparison.

## Timing

Apple M4 Max, Elixir 1.20.5, OTP 29, six schedulers, one caller and
the offline Efficient CPU runtime. All jobs warm up on 60 documents per
dataset. Times are microseconds per document, using the median of run
means and the median of run p95s. Fresh VMs alternate baseline-first
and candidate-first. A positive percentage means slower.

| Profile | Dataset | Redact mean µs | Change | Redact p95 µs | Change | Analyze mean µs |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Fast | Generated Large | 83.0 → 100.2 | +20.7% | 200.6 → 216.2 | +7.8% | 79.1 → 105.9 |
| Fast | Synth v2 | 66.3 → 70.9 | +6.9% | 124.7 → 134.9 | +8.2% | 65.7 → 68.4 |
| Fast | Nemotron | 342.1 → 373.9 | +9.3% | 762.4 → 861.0 | +12.9% | 345.9 → 367.7 |
| Fast | Gretel | 168.7 → 179.8 | +6.6% | 573.7 → 585.3 | +2.0% | 171.4 → 187.9 |
| Fast | Pooled | 152.7 → 165.1 | +8.1% | 525.6 → 542.6 | +3.2% | 158.2 → 169.4 |
| Efficient | Generated Large | 325.9 → 336.7 | +3.3% | 573.0 → 590.5 | +3.0% | 340.1 → 344.8 |
| Efficient | Synth v2 | 315.3 → 323.5 | +2.6% | 599.9 → 620.8 | +3.5% | 307.3 → 317.0 |
| Efficient | Nemotron | 1,714.0 → 1,769.5 | +3.2% | 3,892.5 → 4,030.7 | +3.6% | 1,705.8 → 1,727.2 |
| Efficient | Gretel | 599.3 → 625.8 | +4.4% | 1,121.9 → 1,179.0 | +5.1% | 672.8 → 606.0 |
| Efficient | Pooled | 593.9 → 615.6 | +3.6% | 1,366.6 → 1,422.6 | +4.1% | 642.2 → 606.1 |

Use end-to-end redaction for the performance decision. The four paired
redaction runs keep only durations. The six paired analysis runs use the
existing shared-scanning runner, which retains every result until it computes
digests. Analysis and redaction are separate workloads. The apparent Efficient
analysis speedup comes entirely from Gretel and does not carry over to
redaction. The cause of that difference was not established.

## Callback checks

The candidate passed `mix ci.base` with 1,347 tests, doctests and properties.
Fast passed the repository's 24,576 differential cases and 11,008 callback
checks across four workflows. The additional Efficient check used seed 17039
and count 128. It showed no regression in protected bytes over 1,536 cases.
Both builds failed the Fast callback expectations starting at case 12.
The [reader comparison](readers.exs) continues after mismatches. The complete
traces were identical across builds for all 688 cases with reader expectations,
but 117 differed from the expected values. In 104 cases a callback received an
unexpected value, including cases of a location reader receiving the street.
Treat this as an existing Efficient limitation that needs separate review.
No callback values or document-level records are included in the report.

## Reproduction

Use [the release setup](../release_governance/rc051/REPRODUCE.md) for
the frozen datasets, Gretel fixture, spaCy assets and environment variables.
Prepare a clean v0.5.1 worktree and the candidate, both compiled under
MIX_ENV=test. Use a new private output directory per comparison. From the
candidate root run the following with BASE pointing to the tag checkout,
WORK to the private directory and OBSCURA_RELEASE_GRETEL to heldout.json.

```sh
export MIX_ENV=test ERL_FLAGS="+S 6:6"
python3 eval/postal_location/benchmark.py "$BASE" "$WORK" > results.json
runner="$PWD/eval/postal_location/readers.exs"
(cd "$BASE" && mix run --no-compile "$runner")
mix run --no-compile "$runner"
```

[Aggregate results](results.json) include each run mean and both p50 and
p95. The scorer checks release input digests and baseline counts, per-document
gold equality, agreement between timed analysis and the separate accuracy
replay, and stable result digests within each version. Use --score-only
to recompute from the same private directory. Keep that directory private.
