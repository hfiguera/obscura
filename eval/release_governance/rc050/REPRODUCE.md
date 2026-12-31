# Replaying the 0.5.0 release checks

Run from the review checkout with absolute paths in `base` (tag `v0.4.0`)
and `release` (a clean 0.5.0 checkout). The original measurements used
a local snapshot, `dd48ca0`. The final package snapshot, `8c45d61`, changed
only documentation and a metadata test. Both snapshots predate the review.
For a replay from the release branch or tag, compare the Git object IDs
in [verification.json](verification.json) with
`git -C "$release" rev-parse HEAD:lib HEAD:priv HEAD:mix.lock HEAD:mix.exs HEAD:native HEAD:tooling`.
Verify the rebuilt archive below. Use the actual replay revision for the
timing checks. Keep the original measurements intact.

Use Elixir 1.20.5 and OTP 29.2.1 on Apple silicon with locked dependencies,
the same [selections](../../authoritative/selections), local Emily GPU models
and verified spaCy CPU assets in both checkouts. Set
`OBSCURA_SPACY_MODEL_DIR` to the absolute model path and `baseline` to the
[generated privacy reference](../../privacy_holdout/README.md#reproduce)
from `9121378`. Read the [protocol](PROTOCOL.md) before running.

## Paired comparisons

Keep the temporary directory private. Remove it after reviewing the aggregates.

```sh
set -eu
umask 077
work=$(mktemp -d)
root=$PWD
report=$root/eval/release_governance/rc050
export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
unset GRETEL_HELDOUT OBSCURA_COMPATIBILITY_RUNTIME
for side in before after; do
  tree=$base
  if [ "$side" = after ]; then tree=$release; fi
  (cd "$tree"
    mix run "$root/eval/person_names/run.exs" "$work/$side"
    mix run "$report/../rc040/default.exs" "$work/$side"
    mix run "$report/migration.exs" > "$work/$side.log")
  grep -E '^(fast|efficient|balanced|accurate) ' "$work/$side.log" > "$work/$side.txt"
done
diff -u "$work/before.txt" "$work/after.txt"
(cd "$release"
  mix run eval/operator_privacy/run.exs --output "$work/ops.json"
  mix run eval/privacy_holdout/run.exs --seed 80391 --baseline "$baseline" --output "$work/hold.json")
```

Run timing alone. If a profile crosses the 10% p95 threshold, run the
timing script again with `"$work/repeat"` as the output directory before
scoring. Only flagged profiles use repeat results.

```sh
(cd "$release" && bash eval/person_names/time.sh "$base" "$work/timing")
python3 -B "$report/score.py" "$work" --candidate "$(git -C "$release" rev-parse HEAD)" > "$work/results.json"
```

The scorer checks the input hashes, labels, timing sample sizes, revisions
and backend consistency. Compare the new aggregates with [results.json](results.json).
Timings vary across runs.

## CI and package

Use the [CI matrix](../../../.github/workflows/ci.yml) in clean checkouts
without model overrides. Run `mix ci.optional` on each version too. On
1.20.5 with the spaCy assets available, also run
`MIX_ENV=test mix test test/obscura/spacy/real_model_test.exs --warnings-as-errors`.

Build once on 1.20.5 using the default Mix environment. Run the consumer
script on both 1.17.3 and 1.20.5 with the same archive and the verified
spaCy installation. It requires Bash, Python 3, OpenSSL, Hex, Rebar and
network access to fetch dependencies. It serves the package over loopback
and uses a temporary Hex home. No publishing credentials are needed.

```sh
(cd "$release" && MIX_ENV=dev mix hex.build)
archive="$release/obscura-0.5.0.tar"
bash "$report/consumer.sh" "$archive"
python3 -B -m unittest discover -s eval/release_governance
python3 -B eval/release_governance/review.py --gate --package "$archive"
```
