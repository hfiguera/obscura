# Replaying the 0.4.0 comparison

Use clean checkouts of `8e7c863` (tag `v0.3.0`) and `7ed62e6` (0.4.0).
Set `base` and `release` to their absolute paths. Run from the review
checkout. The [protocol](PROTOCOL.md) defines the workload. Use Elixir
1.20.5, OTP 29.2.1, locked dependencies, the same cached
[selections](../../authoritative/selections), local Emily GPU models
and the verified spaCy CPU installation in both trees. Point
`OBSCURA_SPACY_MODEL_DIR` at the model directory. Keep prediction files private.

## Accuracy and privacy

The original profile run started from `8bd8047` before the version suffix
was removed. The application source, assets and dependency lock are
byte-identical to `7ed62e6`. The [verification record](verification.json)
pins their Git object IDs. The omitted-profile run, timings, privacy controls
and package checks used the final version.

```sh
set -eu
umask 077
work=$(mktemp -d)
root=$PWD
report=$root/eval/release_governance/rc040
export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
unset GRETEL_HELDOUT OBSCURA_COMPATIBILITY_RUNTIME
for side in before after; do
  tree=$base
  if [ "$side" = after ]; then tree=$release; fi
  (cd "$tree"
    mix run "$root/eval/person_names/run.exs" "$work/$side"
    mix run "$report/default.exs" "$work/$side")
done
(cd "$release"
  mix run eval/operator_privacy/run.exs --output "$work/ops.json"
  mix run eval/privacy_holdout/run.exs --seed 80391 --baseline "$baseline" --output "$work/hold.json")
```

Set `baseline` to the generated [privacy reference](../../privacy_holdout/README.md#reproduce)
at `9121378` before running. The named profile comparisons use v0.3.0 as
their baseline. The separate CI privacy differential retains its own pinned
reference.

## Latency and scoring

Run timing alone. The follow-up repeats only Fast to check the p95 alert
without replacing the original two pairs.

```sh
(cd "$release" && bash eval/person_names/time.sh "$base" "$work/timing")
mkdir "$work/repeat"
for pair in 1 2; do
  order="before after"
  if [ "$pair" = 2 ]; then order="after before"; fi
  for side in $order; do
    tree=$base
    if [ "$side" = after ]; then tree=$release; fi
    (cd "$tree" && mix run eval/redaction_coverage/performance.exs fast 1 "$work/repeat/fast-$side-$pair.json")
  done
done
python3 -B "$report/score.py" "$work" > "$work/results.json"
```

The scorer checks text fingerprints, labels, workload, revisions for
timing and backend consistency. Latencies vary between runs. Preserve
the original evidence and review any new results separately.

## Archive

Run `mix hex.build` in the clean release checkout with the default
environment. Use an isolated local Hex registry to install the resulting
tarball on Elixir 1.17.3 and 1.20.5. Verify the outer archive checksum in
both lockfiles. Run the [release checks](../../../docs/release-governance.md#verification)
from the review checkout with the exact tested package. Changes to the
review directory and guides under `docs/` are outside the package.
