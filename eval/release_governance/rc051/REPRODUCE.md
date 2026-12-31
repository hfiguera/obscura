# Replaying the 0.5.1 release checks

Use a clean checkout of tag `v0.5.0` as `base` and a separate checkout
of `a154a82` as `release`. Run the commands below from the review checkout.
Use absolute paths. After a squash, check the source objects and rebuilt
archive against [verification.json](verification.json) and pass the actual
candidate SHA to the scorer.

```sh
git -C "$release" rev-parse HEAD:lib HEAD:priv HEAD:mix.lock HEAD:mix.exs HEAD:native HEAD:tooling
```

Read the [protocol](PROTOCOL.md) first. Use the same locked dependencies,
[three frozen selections](../../authoritative/selections), local Emily GPU
models and verified Efficient CPU installation on both sides. The recorded
runs used an Apple M4 Max, Elixir 1.20.5 and OTP 29.2.1. Set the following
paths before running.

- `OBSCURA_RELEASE_GRETEL` points to the full prepared held-out JSON matching
  the SHA-256 in the [selection manifest](../../efficient/accuracy-selection.json).
- `OBSCURA_EFFICIENT_ASSET_DIR`, `OBSCURA_SPACY_BINARY` and
  `OBSCURA_SPACY_MODEL_DIR` point to the verified installation, worker
  and model directory.
- `baseline` points to the [privacy reference](../../privacy_holdout/README.md#reproduce)
  generated from `9121378` with seed 80391.

## Paired evaluation

Keep all per-document files private. Delete the temporary directory after
the aggregate review. The replay records durations for diagnostics.
Use the separate timed runs for latency comparisons.

```sh
set -eu
umask 077
work=$(mktemp -d)
root=$PWD
report=$root/eval/release_governance/rc051
export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
unset GRETEL_HELDOUT OBSCURA_COMPATIBILITY_RUNTIME
for side in before after; do
  tree=$base
  if [ "$side" = after ]; then tree=$release; fi
  (cd "$tree"
    mix deps.get --check-locked
    mix run "$root/eval/person_names/run.exs" "$work/$side" fast efficient balanced accurate default
    mix run "$report/migration.exs" > "$work/$side.log")
  grep -E '^(fast|efficient|balanced|accurate) ' "$work/$side.log" > "$work/$side.txt"
done
diff -u "$work/before.txt" "$work/after.txt"
(cd "$release"
  mix run eval/operator_privacy/run.exs --output "$work/ops.json"
  mix run eval/privacy_holdout/run.exs --seed 80391 --baseline "$baseline" --output "$work/hold.json")
```

Run timing alone. The first sample uses the established 192 documents.
Each subsequent sample takes one document at the midpoint of each of 64
equal-count byte-length strata in a single dataset, then orders them by
text digest. Both versions use the same harness. Two pairs reverse order.
Each run warms the profile before measuring one caller. It traverses
each sample 40 times for Fast, five for Efficient and once for each GPU profile.

```sh
bash "$report/time.sh" "$base" "$release" "$work/timing" "$OBSCURA_RELEASE_GRETEL"
# Additional diagnostic after the initial Accurate result on Synth v2
bash "$report/time.sh" "$base" "$release" "$work/sensitivity" "$OBSCURA_RELEASE_GRETEL" accurate
# Repeat if that diagnostic crosses 10% on the standard workload, as recorded here
bash "$report/time.sh" "$base" "$release" "$work/confirm" "$OBSCURA_RELEASE_GRETEL" accurate
python3 -B "$report/score.py" "$work" --candidate "$(git -C "$release" rev-parse HEAD)" > "$work/results.json"
```

The scorer requires a repeat for any profile above 10% median p95 growth
on the 192-document workload. If requested, rerun the timing command with
`"$work/repeat"` as the output directory and the flagged profile names
after the Gretel path. Score again. Compare the aggregates with
[results.json](results.json). Timing varies by run.

## CI and archive

In clean checkouts with model overrides unset, follow the
[CI matrix](../../../.github/workflows/ci.yml) and run `mix ci.optional`
on each runtime. On 1.20.5 also run the following with the spaCy assets.

```sh
MIX_ENV=test mix test test/obscura/spacy/real_model_test.exs --warnings-as-errors
(cd "$release" && MIX_ENV=dev mix hex.build)
archive="$release/obscura-0.5.1.tar"
shasum -a 256 "$archive"
mkdir -p "$work/unpacked"
tar -xOf "$archive" contents.tar.gz | tar -xzf - -C "$work/unpacked"
```

Use fresh Mix homes with runtime-matched Hex and Rebar installations.
On 1.17.3 run the unpacked package verification from outside the checkout.
On both 1.17.3 and 1.20.5 run the consumer and hybrid checks with the
same archive and assets. The consumer uses a temporary loopback registry
and needs Python 3, Bash, OpenSSL and access to fetch dependencies.

```sh
(cd "$work" && MIX_ENV=prod elixir "$release/scripts/verify_hex_package.exs" "$work/unpacked")
bash "$report/consumer.sh" "$archive"
(cd "$work" && MIX_ENV=prod elixir "$report/hybrid.exs" "$work/unpacked")
python3 -B -m unittest discover -s eval/release_governance
python3 -B eval/release_governance/review.py --gate --package "$archive"
```
