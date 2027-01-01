# Replaying the 0.5.4 release checks

Use separate clean checkouts of v0.5.3 and the package snapshot
`9ad638585c505ffaf3898ce66abeb04874784545`. Set `base` and `release`
to their absolute paths. Run from the release review checkout. After a
squash, use the release tag as the candidate and compare its package and
source objects with `verification.json`. Pass the
actual candidate revision to the scorer.

Read the [protocol](PROTOCOL.md). Use the same checked-in selections,
cached Nemotron subset, verified Efficient assets, offline Emily models
and [environment variables](../rc052/REPRODUCE.md) as the previous
release. Both checkouts need access to the Nemotron subset under
`.cache/obscura-research/datasets`. Set `baseline` to the synthetic
[holdout reference](../../privacy_holdout/README.md#reproduce) from
`9121378` for seed 80391. Keep individual records and timings private.

## Model and privacy checks

```sh
set -eu
umask 077
root=$PWD
report=$root/eval/release_governance/rc054
work=$(mktemp -d)
export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
unset GRETEL_HELDOUT OBSCURA_COMPATIBILITY_RUNTIME
for side in before after; do
  tree=$base
  if [ "$side" = after ]; then tree=$release; fi
  (cd "$tree"
    mix deps.get --check-locked
    mix compile
    mix run --no-compile "$root/eval/person_names/run.exs" "$work/$side" fast efficient balanced accurate default
    mix run --no-compile "$report/tokens.exs" > "$work/$side-tokens.txt"
    mix run --no-compile "$report/../rc052/readers.exs" > "$work/$side-readers.json"
    mix run --no-compile "$root/eval/postal_location/gates/controls.exs" > "$work/$side-controls.json"
    mix run --no-compile "$report/../rc051/migration.exs" > "$work/$side.log")
  grep -E '^(fast|efficient|balanced|accurate) ' "$work/$side.log" > "$work/$side.txt"
done
diff -u "$work/before-tokens.txt" "$work/after-tokens.txt"
diff -u "$work/before.txt" "$work/after.txt"
(cd "$release"
  mix run --no-compile "$report/../rc053/recognizers.exs"
  mix run --no-compile "$report/recognizers.exs"
  mix run --no-compile eval/operator_privacy/run.exs --output "$work/ops.json"
  mix run --no-compile eval/privacy_holdout/run.exs --seed 80391 --baseline "$baseline" --output "$work/hold.json")
```

The additional tokenizer comparison checks identical token IDs and decoded
character offsets for 176 inputs per encoding. It also verifies byte and
text round trips. Compare the seven aggregate hashes under `tokenizer`
in `verification.json` using the same Elixir and OTP versions.

Run the [standard latency panel](../rc052/REPRODUCE.md#standard-latency-gate)
alone, using the 0.5.4 scorer. The primary sample has 192 documents.
Separate diagnostics measure 64 documents from each selection.

```sh
runner="$report/../rc051/time.sh"
candidate=$(git -C "$release" rev-parse HEAD)
bash "$runner" "$base" "$release" "$work/timing" "$OBSCURA_RELEASE_GRETEL"
alerts=$(python3 -B "$report/score.py" "$work" --candidate "$candidate" --alerts)
if [ -n "$alerts" ]; then
  bash "$runner" "$base" "$release" "$work/repeat" "$OBSCURA_RELEASE_GRETEL" $alerts
fi
python3 -B "$report/score.py" "$work" --candidate "$candidate" > "$work/results.json"
```

Compare the aggregate counts with `results.json`. Timings
vary. Delete the private replay files after checking the aggregates.

## CI and consumers

With model overrides unset, follow the [CI matrix](../../../.github/workflows/ci.yml)
and run `mix ci.optional` on each version. On the current runtime use
the verified Efficient installation and cached Emily models to run both
integration suites.

```sh
(cd "$release"
  MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise \
    OBSCURA_EMILY_DEVICE=gpu mix test.integration
  MIX_ENV=dev mix hex.build)
archive="$release/obscura-0.5.4.tar"
shasum -a 256 "$archive"
mkdir -p "$work/unpacked"
tar -xOf "$archive" contents.tar.gz | tar -xzf - -C "$work/unpacked"
```

Set `OBSCURA_SPACY_MODEL_DIR` for the integration tests. Use matching Hex and
Rebar installations. Verify the unpacked package on Elixir 1.17.3. Run
the consumer and hybrid scripts on both 1.17.3 and 1.20.5. Each consumer
uses a temporary local registry and checks the installed archive digest.

```sh
(cd "$work" && MIX_ENV=prod elixir "$release/scripts/verify_hex_package.exs" "$work/unpacked")
bash "$report/consumer.sh" "$archive"
(cd "$work" && MIX_ENV=prod elixir "$report/hybrid.exs" "$work/unpacked")
python3 -B -m unittest discover -s eval/release_governance
python3 -B eval/release_governance/review.py --gate --package "$archive"
```
