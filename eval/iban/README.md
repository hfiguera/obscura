# IBAN detection comparison

Baseline `fd19e08` on `main`. This focused comparison covers all four
stable profiles. The [authoritative benchmarks](../authoritative/README.md)
remain separate.

## Frozen documents

We compared the same 648 generated holdouts, 1,500 Synth v2 documents
and 500 Nemotron documents, checking input hashes, labels, exact matches
after conflict resolution and byte ranges replaced by anonymization.
Only Synth has actual IBANs. All 21 are British. Nemotron has 25 SWIFT/BIC
codes mapped to `:iban` in the evaluation taxonomy. We kept these in the
all-entity regression check and excluded them from the IBAN denominator.

| Profile | Exact IBANs | Fully covered IBANs | New labeled bytes covered | Lost exact matches of any type |
| --- | ---: | ---: | ---: | ---: |
| Fast | 15 → 21 | 15 → 21 | 118 | 0 |
| Efficient | 15 → 21 | 15 → 21 | 118 | 0 |
| Balanced | 15 → 21 | 15 → 21 | 118 | 0 |
| Accurate | 15 → 21 | 15 → 21 | 118 | 0 |

Each profile changed the same six documents. Five numbers were exposed
on main and a card detector covered only part of the sixth. The previous
pattern could start at the “fr” in “from” or consume words after a number.
The new scanner requires two check digits and stops at the national length.
There were no extra IBAN predictions, newly exposed labeled bytes or changes
to unlabeled coverage. The 320 additional name controls were unchanged.

## Registry examples

The [SWIFT ISO 13616 registry, release 103](https://www.swift.com/sites/default/files/files/iban-registry_4.pdf)
provides one electronic example for each of 89 national layouts. The
[extractor](registry.py) checks the reported length, character classes
and recomputed check digits independently of the Elixir validator.

Exact IBAN spans per profile on the [focused cases](run.exs) were identical
across Fast, Efficient, Balanced and Accurate.

| Input for each national example | Main | Branch |
| --- | ---: | ---: |
| Compact | 4/89 | 89/89 |
| Compact in “from … was received.” | 0/89 | 89/89 |
| Lowercase groups of four in the same sentence | 0/89 | 89/89 |
| After a malformed `GB00` prefix | 0/89 | 89/89 |
| Invalid check digits or appended digit, false IBAN detections | 0/178 | 0/178 |

The first three positive cases also produced exactly the expected
replacement text. In the prefix case, Efficient additionally masked
`GB00 ` for the same 23 examples on both revisions. Its person model
covered that prefix and the number together on main. The new IBAN span
wins the overlap while the anonymizer still protects the prefix.
These constructed cases test extraction and cannot estimate production
recall or verify account ownership.

## Warm redaction latency

We used the [existing timing workload](../redaction_coverage/performance.exs)
with 192 length-stratified documents, 32 warmup calls, one caller and six
BEAM schedulers on Elixir 1.20.5 and OTP 29. Each profile ran in a fresh
process in both orders, main first and then branch first. The table gives
the median of the two process percentiles in milliseconds. Fast ran 7,680
calls per process, Efficient 960, and Balanced and Accurate 192 each.
Efficient used local spaCy. Balanced and Accurate used Emily on GPU
with fallback disabled.

| Profile | p50 main → branch (ms) | p95 main → branch (ms) | p95 change |
| --- | ---: | ---: | ---: |
| Fast | 0.1050 → 0.1115 | 0.5285 → 0.6280 | +18.83% |
| Efficient | 0.3855 → 0.3745 | 2.0790 → 1.9865 | −4.45% |
| Balanced | 17.0690 → 16.9680 | 18.5470 → 18.5400 | −0.04% |
| Accurate | 35.8895 → 34.2160 | 52.2320 → 38.2055 | −26.85% |

**Fast crossed the [15% latency alert](../../docs/benchmark-status.md#regression-policy).**
Both p95 pairs increased, from 522 to 639 µs and from 535 to 617 µs.
We repeated the Fast run changing only how often the same documents
were passed to one worker. With 10, 20, 40 and 80 repetitions, p95
went from 605 to 598, 630 to 632, 532 to 638 and 523 to 524 µs
respectively. Only the standard 40-repeat workload reproduced the
increase. An isolated recognizer check on the same documents added
about 1 µs per call on average. The cause of the larger end-to-end
difference remains unresolved.

Accurate had a slow second baseline run (66.955 ms p95, compared with
37.509 ms in the first). The branch measured 37.658 and 38.753 ms.
These measurements do not establish a GPU speedup.

## Verification

The full profile comparison preceded the final scanner optimization.
Replaying all 2,648 frozen documents and 534 registry cases through
both scanner versions produced identical IBAN results on every input.
The latency table uses the final code. The base CI suite passed 1,240
checks, with zero privacy regressions in 24,576 differential cases.
All 11,008 callback checks and six real spaCy tests passed.

## Reproduction

Use the same models and dataset cache in both checkouts. Follow the
[profile benchmark setup](../person_names/README.md) for local spaCy and
Emily GPU assets. Set `base` to the baseline checkout and `pdf` to a local
copy of the linked registry. Run from the candidate checkout. Keep the
registry and derived example file private to the run.

```sh
set -eu
umask 077
out=$(mktemp -d)
pdftotext -layout "$pdf" "$out/registry.txt"
python3 eval/iban/registry.py "$out/registry.txt" --examples "$out/examples.txt" > "$out/layouts.csv"
cmp priv/obscura/iban_formats.csv "$out/layouts.csv"

export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
unset GRETEL_HELDOUT
script=$PWD/eval/iban/run.exs
(cd "$base" && mix run "$script" "$out/examples.txt")
mix run "$script" "$out/examples.txt"
(cd "$base" && mix run eval/person_names/run.exs "$out/main")
mix run eval/person_names/run.exs "$out/branch"
bash eval/person_names/time.sh "$base" "$out/timing"
python3 -B eval/iban/score.py "$out/main" "$out/branch" "$out/timing"
```

The focused runner counts tuples of case, exact span, exact replacement
text and whether the prefix changed. For negative controls the second
field means no IBAN was detected. The frozen comparison reuses the
existing profile harness and reports only aggregate counts and timings.

For a registry update, check [SWIFT’s latest publication](https://www.swift.com/standards/data-standards/iban-international-bank-account-number).
Review changes in the number of entries and the national structures,
regenerate the CSV and update the release references, expected counts
and tests together. The CSV encodes each position after the header as
`n` for a digit, `a` for a letter or `c` for either.
