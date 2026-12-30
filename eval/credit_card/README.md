# Payment card detection comparison

Baseline `07d8ce8` on `main`. This focused comparison uses the existing
[profile harness](../person_names/run.exs) and keeps the
[authoritative benchmarks](../authoritative/README.md) unchanged.

## Frozen documents

The 648 generated holdouts, 1,500 Synth v2 documents and 500 Nemotron
documents include 243 spans mapped to `:credit_card`. We separated them
by source label and independently recomputed Luhn check digits in
[labels.exs](labels.exs). A checksum pass cannot prove issuer assignment.

| Annotation | Count | On main | On branch |
| --- | ---: | ---: | ---: |
| 13–19 digits passing Luhn | 135 | 135 | 135 |
| 12 digits passing Luhn | 10 | 0 | 10 |
| Failed Luhn | 67 | 0 | 0 |
| CVV | 31 | 0 | 0 |

All ten short numbers were labeled as cards in Synth v2. Nine fall in
[Visa's published Maestro ranges](https://design.visa.com/patterns/card-input/).
The other prefix, `0604`, appears in [Faker's synthetic Maestro generator](https://github.com/joke2k/faker/blob/master/faker/providers/credit_card/__init__.py).
The surrounding card label supplies the evidence for that case. The
detector has no special rule for that prefix. [Mastercard's rules](https://www.mastercard.com/content/dam/public/mastercardcom/lac/cl/home/Reglas_y_Procedimientos_de_Seguridad.pdf#page=44)
allow 12-digit account numbers for Maestro and Cirrus.

The failed checksums and CVVs all come from Nemotron. They remain in the
overall score. Dividing exact matches by all 243 mapped labels gives
55.6% on main and 59.7% on the branch. Among the 145 numbers passing
Luhn, exact recall rose from 93.1% to 100%. This sample cannot estimate
recall for issued cards or arbitrary production data.

## Coverage and negative controls

Each profile recovered the same ten exact matches and covered 120
additional annotated bytes. The [paired comparison](score.py) checked
document hashes and all labels, including non-card entities. No exact
matches or protected bytes were lost. No unlabeled bytes changed, and
all 320 additional name controls produced the same output.

Five pre-existing unmatched card predictions per profile overlap two
device identifiers, two IBANs and a driver’s license. These other numbers
also pass Luhn. This change preserves their previous redaction coverage.
The 67 failed checksums remained exposed. Efficient covered one CVV
as a location. No profile identified a CVV as a card number.

The [focused cases](cases.exs) count a positive only when the analyzer
returns the exact card span and the anonymizer produces precisely the
expected text. There are 25 examples across five short numbers and five
separator styles, two labeled examples outside the prefix ranges, three
boundary cases and three longer controls. The 26 negatives include phone
numbers, order and invoice identifiers, bad checksums, a number without
sufficient context, an overlong run and standalone security codes.

| Profile | Frozen exact matches, out of 145 | Focused positives, out of 33 | False cards in 26 negatives |
| --- | ---: | ---: | ---: |
| Fast | 135 → 145 | 3 → 33 | 0 → 0 |
| Efficient | 135 → 145 | 3 → 33 | 0 → 0 |
| Balanced | 135 → 145 | 3 → 33 | 0 → 0 |
| Accurate | 135 → 145 | 3 → 33 | 0 → 0 |

## Warm redaction latency

We ran the [existing redaction workload](../redaction_coverage/performance.exs)
on clean builds, with 192 length-stratified documents, 32 warmup calls,
one caller and six BEAM schedulers on Elixir 1.20.5 and OTP 29. The two
paired runs used fresh processes in opposite orders. Each process measured
7,680 Fast calls, 960 Efficient calls or 192 calls per GPU profile.
Efficient used local spaCy. Balanced and Accurate used Emily on GPU
with fallback disabled.

The table gives the median of the two process percentiles, in milliseconds.

| Profile | p50 main → branch (ms) | p95 main → branch (ms) | p95 change |
| --- | ---: | ---: | ---: |
| Fast | 0.1110 → 0.1065 | 0.6335 → 0.6215 | -1.89% |
| Efficient | 0.3920 → 0.3785 | 2.0595 → 2.0275 | -1.55% |
| Balanced | 21.6545 → 21.3725 | 32.1705 → 29.1775 | -9.30% |
| Accurate | 38.8535 → 39.8200 | 57.2310 → 52.8355 | -7.68% |

No profile crossed the [15% latency alert](../../docs/benchmark-status.md#regression-policy).
Accurate p50 rose by 2.5%. Balanced p95 fell from 37.668 to 29.995 ms
in the first pair and rose from 26.673 to 28.360 ms in the second.
These short runs cannot establish a sustained speedup.

## Verification

The base CI suite passed 1,247 tests, including the payment card boundary
and model validation tests. The privacy differential found zero regressions
in 24,576 cases. All 11,008 callback checks and six real spaCy tests passed.

## Reproduction

Use local spaCy and Emily GPU assets and the same [locked datasets](../authoritative/selections)
in both checkouts. Set `base` to the baseline checkout and run from the branch.
Use a private directory for intermediate files containing labels and offsets.

```sh
set -eu
umask 077
out=$(mktemp -d)
export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
unset GRETEL_HELDOUT
script=$PWD/eval/credit_card/cases.exs
(cd "$base" && mix run "$script")
mix run "$script"
mix run eval/credit_card/labels.exs "$out/labels.json"
(cd "$base" && mix run eval/person_names/run.exs "$out/main")
mix run eval/person_names/run.exs "$out/branch"
bash eval/person_names/time.sh "$base" "$out/timing"
python3 -B eval/credit_card/score.py "$out/main" "$out/branch" "$out/labels.json" "$out/timing"
```
