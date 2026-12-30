# Person recognition before and after token parsing

Compared `44813be` (main after PR #62) with `0eb9d35`. This is a focused
comparison of the shared person rules. It does not replace the
[authoritative benchmark](../authoritative/README.md).
[Aggregate results](results.json) include the counts for each dataset.

## Frozen documents

The three [locked selections](../authoritative/selections) contain
648 generated template holdouts, 1,500 Synth v2 documents and 500
Nemotron documents. They contain 2,015 person annotations. Each arrow
compares the original recognizer with the token parser, pooling counts
across the 2,648 documents before computing ratios.

| Profile | Exact people | False positives | Precision | Recall | F1 | Fully protected people |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 569 → 596 | 68 → 62 | 89.32 → 90.58% | 28.24 → 29.58% | 42.91 → 44.59% | 632 → 665 |
| Efficient | 1,233 → 1,235 | 843 → 843 | 59.39 → 59.43% | 61.19 → 61.29% | 60.28 → 60.35% | 1,828 → 1,830 |
| Balanced | 1,427 → 1,428 | 394 → 392 | 78.36 → 78.46% | 70.82 → 70.87% | 74.40 → 74.47% | 1,832 → 1,833 |
| Accurate | 1,427 → 1,428 | 394 → 392 | 78.36 → 78.46% | 70.82 → 70.87% | 74.40 → 74.47% | 1,832 → 1,833 |

No profile lost an exact match of any type or exposed a previously
protected annotated byte in the measured documents. Fast protected 298
additional annotated bytes, Efficient 13, and Balanced and Accurate two
each. The default `:regex_only` path does not recognize people. Its
predictions and replacement ranges stayed identical in all comparisons.

Fast gained 25 exact matches on Synth v2 and two on Nemotron. Generated
holdout results were unchanged. On Nemotron the count of false positives
increased from 19 to 22, even as precision rose from 8/27 to 10/32.
Three new full-name predictions each span two separately labeled first
and last names. They count as false positives under exact matching.
The intervening one-byte gaps account for all three newly replaced bytes
outside annotations in these datasets. This is a development sample
used while refining the field triggers.

## Additional checks

The [Gretel test selection](../efficient/accuracy-selection.json) contains
5,000 synthetic English documents. We selected the 168 with name-related
cues using a fixed text filter in [run.exs](run.exs). This deliberately
enriches the sample for the affected contexts. It contains 116 annotated
people and cannot estimate general prose performance.

| Profile | Exact people | False positives | Fully protected people | Added annotated bytes | Added bytes outside labels |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 0 → 87 | 2 → 5 | 0 → 87 | 1,548 | 16 |
| Efficient | 100 → 109 | 58 → 55 | 101 → 110 | 131 | 0 |
| Balanced | 107 → 111 | 26 → 20 | 108 → 112 | 10 | 0 |
| Accurate | 107 → 111 | 26 → 20 | 108 → 112 | 10 | 0 |

One new Fast person prediction coincided with a location annotation and
two others covered eight unlabeled bytes each. No exact matches or
protected annotated bytes were lost. Unlabeled text can still be sensitive.

The 320 hand-authored controls cross four cues with eight names and
eight endings, plus 64 negative examples. They isolate expected behavior
and were visible during development. All four profiles found all 256
names exactly. Fast and Efficient each returned zero person predictions
on negatives. Balanced and Accurate each returned 11. The model can
predict a person independently of the rules.

## Method

Each revision uses the same offline models. Efficient uses native spaCy
on CPU. Balanced and Accurate require Emily on GPU and fail on fallback.
The host was an Apple M4 Max running Elixir 1.20.5 and OTP 29.2.1 with
six schedulers. For accuracy, one inference per input provides both views,
following the [detection diagnostics](../detection_error_analysis/run.exs).
The script analyzes with conflicts disabled, resolves the default detection
spans, and separately anonymizes the complete candidates. A person match
requires the exact type and UTF-8 byte range. Full protection counts any
replacement that covers the annotation, regardless of type. Losses and
gains use the union of ranges within each document. A gain cannot cancel
a loss. Model probabilities, thresholds and the rule score are unchanged.

## Warm redaction latency

The [existing timing workload](../redaction_coverage/performance.exs)
calls `Obscura.redact/2` on 192 length-stratified documents with one
caller. Each process warms up on 32 documents and then measures 7,680
calls for Fast, 960 for Efficient and 192 for each GPU profile.
We ran baseline then candidate and repeated in reverse order with
fresh runtimes. The first round overlapped with local CI. We repeated
both orders after CI finished. The table shows the median of the two
process percentiles from the isolated round, in milliseconds.

| Profile | p50 before → after | p95 before → after | Change in p95 |
| --- | ---: | ---: | ---: |
| Fast | 0.1180 → 0.1140 | 0.5375 → 0.5425 | +0.93% |
| Efficient | 0.4345 → 0.4100 | 2.1080 → 2.0350 | -3.46% |
| Balanced | 23.6375 → 22.8535 | 36.4200 → 31.2610 | -14.17% |
| Accurate | 41.1420 → 42.4435 | 61.7105 → 60.1890 | -2.47% |

Individual times varied between processes, particularly on GPU. Fast
p95 moved in opposite directions in the two isolated pairs. Its first
round showed +9.35% while CI was active. Both rounds are retained in
[the results](results.json). Two pairs per round cannot establish a
stable speedup or a production latency bound.

## Validation

The standard `mix ci.base` run passed 1,197 checks, with 23 optional
checks excluded. The privacy differential found zero regressions in
24,576 cases. All 11,008 callback checks and six separate spaCy model
tests passed.

Running the full unit suite with `OBSCURA_REAL_MODEL_BACKEND=emily`
and seed 864181 also reproduced two failures on **both** revisions.
The GLiNER relative-position test failed to load a Metal integer kernel
and the Privacy Filter checkpoint test used an unsupported FP8 type.
Both tests passed in isolation. The GPU comparisons above used the real
Balanced and Accurate profiles successfully.

## Reproduce

Use two checkouts with locked dependencies, cached models, and the three
[frozen datasets](../redaction_coverage/README.md) available in both.
Prepare the [Gretel test data](../efficient/prepare_accuracy.py) in the
candidate checkout. Run from the candidate checkout, setting `base` to
the absolute baseline checkout path. Keep individual results private.

```bash
set -e
umask 077
root=$PWD
work=$(mktemp -d)
export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
unset GRETEL_HELDOUT
python3 -B -m unittest discover -s eval/person_names
for version in before after; do
  tree=$root
  if [[ $version == before ]]; then tree=$base; fi
  (cd "$tree"
   mix run "$root/eval/person_names/run.exs" "$work/$version"
   GRETEL_HELDOUT="$root/.cache/efficient/gretel/heldout.json" \
     mix run "$root/eval/person_names/run.exs" "$work/$version")
done
bash eval/person_names/time.sh "$base" "$work/initial"
bash eval/person_names/time.sh "$base" "$work/isolated"
python3 -B eval/person_names/compare.py "$work/before" "$work/after" \
  "$work/isolated" "$work/initial" > "$work/results.json"
```

The comparison checks input hashes and gold labels across revisions,
then exits unsuccessfully on any lost exact match or annotated byte.
Review false positives, extra replacement and timing separately.
