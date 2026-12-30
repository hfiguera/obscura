# Person recognition before and after token parsing

Compared `44813be` (main after PR #62) with `2d7d39c`. This is a focused
comparison of the shared person rules after replacing sentence-specific
patterns with a token grammar and local context. It does not replace the
[authoritative benchmark](../authoritative/README.md).
[Aggregate results](results.json) include the counts for each dataset.

## Scope

The deterministic recognizer indexes nearby context words, tokenizes
the surrounding text with original UTF-8 byte offsets, and considers
up to six name parts at a time. It uses the same grammar for introductions,
speech, family relationships and other supported contexts. Explicit
personal cues carry more weight than indirect evidence when a surname
could also be an organization suffix. This ordering controls acceptance.
The emitted score stays at 0.77 for compatibility. It does not represent a calibrated
probability. Structured contact layouts, titles and bylines still have
separate rules. No name dictionary or additional runtime is required.

The [token tests](../../test/obscura/recognizer/person_tokens_test.exs)
cover ambiguous surnames, line wrapping, rephrased questions and UTF-8
ranges. The [boundary tests](../../test/obscura/recognizer/person_boundary_test.exs)
check what a callback receives when a model includes an adjacent label.
The timing corpus and the frozen selections do not exercise every one
of these edge cases.

## Frozen documents

The three [locked selections](../authoritative/selections) contain
648 generated template holdouts, 1,500 Synth v2 documents and 500
Nemotron documents. They contain 2,015 person annotations. Each arrow
compares the original recognizer with the token parser, pooling counts
across the 2,648 documents before computing ratios.

| Profile | Exact people | False positives | Precision | Recall | F1 | Fully protected people |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 569 → 612 | 68 → 61 | 89.32 → 90.94% | 28.24 → 30.37% | 42.91 → 45.54% | 632 → 683 |
| Efficient | 1,233 → 1,241 | 843 → 840 | 59.39 → 59.63% | 61.19 → 61.59% | 60.28 → 60.60% | 1,828 → 1,836 |
| Balanced | 1,427 → 1,428 | 394 → 390 | 78.36 → 78.55% | 70.82 → 70.87% | 74.40 → 74.51% | 1,832 → 1,833 |
| Accurate | 1,427 → 1,428 | 394 → 390 | 78.36 → 78.55% | 70.82 → 70.87% | 74.40 → 74.51% | 1,832 → 1,833 |

No profile lost an exact match of any type or exposed a previously
protected annotated byte in the measured documents. Fast protected 535
additional annotated bytes, Efficient 105, and Balanced and Accurate two
each. The comparison covers the four stable profiles. Fast is now the
default when callers omit `profile:`.

Fast gained 39 exact names on Synth v2 and four on Nemotron. The
generated holdout counts were unchanged. On Nemotron, false positives
rose from 19 to 23. All four new false positives joined separately
annotated first and last names. The spaces between them account for
the four newly masked bytes outside annotations. Each stable profile
also masked four fewer unannotated bytes on Synth v2. These selections
were used during development, so the results do not establish expected
accuracy on new inputs. Fast still missed 1,403 of 2,015 exact names.

## Additional checks

The [Gretel test selection](../efficient/accuracy-selection.json) contains
5,000 synthetic English documents. We selected the 168 with name-related
cues using a fixed text filter in [run.exs](run.exs). This deliberately
enriches the sample for the affected contexts. It contains 116 annotated
people and cannot estimate general prose performance.

| Profile | Exact people | False positives | Fully protected people | Added annotated bytes | Added bytes outside labels |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 0 → 87 | 2 → 5 | 0 → 87 | 1,548 | 16 |
| Efficient | 100 → 109 | 58 → 54 | 101 → 110 | 131 | 0 |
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

### Person callback checks

[Five synthetic cases](callbacks.exs) exercise `Jordan Bank`, a wrapped
surname, two different form labels and a rephrased direct question.
Each check requires exactly one callback containing only the expected
name, and checks every byte of the resulting text. All four profiles
passed all five cases. On main, Fast passed two, Efficient passed four
and both GPU profiles passed five. Fast missed the two names next to
form labels and the name in the question. Efficient included the first
word of `Order ID` in a name.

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
fresh runtimes after CI finished. Balanced p95 changed from 18.41 to
40.76 ms in the first pair and from 31.57 to 30.25 ms in the second.
We repeated both orders for all profiles to check the variation.
The table shows the median of all four process percentiles for each
version, in milliseconds. The JSON retains both rounds under
`initial_redact_us` and `redact_us`.

| Profile | p50 before → after | p95 before → after | Change in p95 |
| --- | ---: | ---: | ---: |
| Fast | 0.1155 → 0.1030 | 0.5205 → 0.5175 | -0.58% |
| Efficient | 0.4100 → 0.3675 | 2.0090 → 1.9920 | -0.85% |
| Balanced | 20.2990 → 20.3290 | 25.7315 → 29.5230 | +14.73% |
| Accurate | 39.2290 → 40.0325 | 56.0470 → 54.3630 | -3.00% |

Balanced p95 increased in two pairs and decreased in two. Both increases
exceeded the [15% latency alert](../../docs/benchmark-status.md#regression-policy).
The increase in the median warrants monitoring. Variation between GPU
runs makes the size and cause of the slowdown uncertain.

An earlier version of the parser increased Fast p95 by about 30%. After
indexing the context vocabulary and limiting classification to nearby
words, we repeated the complete comparison. Across the four stable profiles,
the predictions and replacement ranges were identical
to those before this optimization. The table and JSON show the final
implementation. Four pairs of measurements cannot establish a stable
speedup or a production latency bound.

## Validation

`mix ci.base` passed with 1,205 standard checks and 23 optional checks
excluded. The privacy differential found zero regressions in 24,576
cases. All 11,008 callback checks and six separate spaCy model tests
passed. An earlier run of the bounded-worker test timed out while
benchmarking. The complete rerun passed without changes to the test.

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
   mix run "$root/eval/person_names/callbacks.exs"
   mix run "$root/eval/person_names/run.exs" "$work/$version"
   GRETEL_HELDOUT="$root/.cache/efficient/gretel/heldout.json" \
     mix run "$root/eval/person_names/run.exs" "$work/$version")
done
bash eval/person_names/time.sh "$base" "$work/initial"
bash eval/person_names/time.sh "$base" "$work/repeat"
python3 -B eval/person_names/compare.py "$work/before" "$work/after" \
  "$work/repeat" "$work/initial" > "$work/results.json"
```

The comparison checks input hashes and gold labels across revisions,
then exits unsuccessfully on any lost exact match or annotated byte.
Review false positives, extra replacement and timing separately.

## Changing the default to Fast

We separately compared calls that omit `profile:` with the previous
default at `904e90d`. On the 2,648 frozen documents, predictions or
replacement ranges changed in 1,265 documents. Across all entity types,
Fast protected 33,149 additional annotated bytes and masked 378 additional
bytes outside annotations. It lost no exact matches and exposed no
previously protected annotated bytes. Predictions and replacement ranges
matched explicit Fast at `904e90d` on all frozen documents and 320 controls.

The broader rules cost more time per document. We timed `Obscura.redact/2`
on the frozen documents in a local test build, first at `904e90d`, then
with the new default, and repeated in reverse order. Each process warmed
up both options and measured three passes per option, alternating their
order. These are medians of six per-pass percentiles in microseconds.

| Revision | Profile option | p50 | p95 |
| --- | --- | ---: | ---: |
| `904e90d` | Omitted | 67 | 318.5 |
| `904e90d` | `:fast` | 141.5 | 599.5 |
| New default | Omitted | 149.5 | 619.5 |
| New default | `:fast` | 140.5 | 584 |

The small differences between the Fast runs varied across passes.
Measure representative inputs before setting latency budgets.
