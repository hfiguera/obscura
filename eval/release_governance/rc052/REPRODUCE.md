# Replaying the 0.5.2 release checks

Use a clean checkout of tag `v0.5.1` as `base` and a separate checkout
of `a11058d` as `release`. Run the commands below from the review checkout.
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
report=$root/eval/release_governance/rc052
export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
unset GRETEL_HELDOUT OBSCURA_COMPATIBILITY_RUNTIME
for side in before after; do
  tree=$base
  if [ "$side" = after ]; then tree=$release; fi
  (cd "$tree"
    mix deps.get --check-locked
    mix run "$root/eval/person_names/run.exs" "$work/$side" fast efficient balanced accurate default
    mix run "$report/readers.exs" > "$work/$side-readers.json"
    mix run "$root/eval/postal_location/gates/controls.exs" > "$work/$side-controls.json"
    mix run "$report/../rc051/migration.exs" > "$work/$side.log")
  grep -E '^(fast|efficient|balanced|accurate) ' "$work/$side.log" > "$work/$side.txt"
done
diff -u "$work/before.txt" "$work/after.txt"
(cd "$release"
  mix run eval/operator_privacy/run.exs --output "$work/ops.json"
  mix run eval/privacy_holdout/run.exs --seed 80391 --baseline "$baseline" --output "$work/hold.json")
```

## Fresh and reused workers

Run on an otherwise idle machine. The worker comparison uses the full four
selections in each round. It verifies the ordered outputs of `analyze/2`
and `redact/2`, and separately the outputs of `analyze_many/2` followed
by `anonymize/3`. Each side must reproduce the corresponding output hash
in the [reviewed postal comparison](../../postal_location/detach/results.json)
on fresh and reused workers. The timed passes measure only `redact/2`
and `analyze_many/2` respectively.

```sh
python3 -B "$report/workers.py" verify "$work" "$base" "$release"
python3 -B "$report/workers.py" time "$work" "$base" "$release"
python3 -B "$report/workers.py" score "$work" "$base" "$release" > "$work/worker-results.json"
```

Each VM primes the native model pool and shared code once per profile.
A cold worker processes one document or one batch. A warm worker first
handles 60 documents or two batches and then processes a whole selection.
The timer excludes spawning, messaging and loading models. Both builds
receive identical slices of the same JSON representation. Neither caller
copies individual documents before dispatch. Native batch analysis handles
input ownership internally. Each dataset ends with a batch of up to 32.
The build order reverses every round and mode order every two rounds.

The [worker report](worker-results.json) gives microseconds per call, the
mean of each round, the median of those means, median p50 and p95, and
the median cost per document. Pooled rounds combine individual calls
across datasets before computing statistics. Tail latency for batch
analysis is per batch. Keep individual replays private.

## Standard latency gate

Run timing alone. The first sample uses the established 192 documents.
Each subsequent sample takes one document at the midpoint of each of 64
equal-count byte-length strata in a single dataset, then orders them by
text digest. Both versions use the same harness. Two pairs reverse order.
Each run warms the profile before measuring one caller. It traverses
each sample 40 times for Fast, five for Efficient and once for each GPU profile.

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

Compare the aggregate evidence with [results.json](results.json).
Latency varies across runs. Review profile and split deltas independently.

## CI and archive

In clean checkouts with model overrides unset, follow the
[CI matrix](../../../.github/workflows/ci.yml) and run `mix ci.optional`
on each runtime. On 1.20.5 also run the following with the spaCy assets.

```sh
MIX_ENV=test mix test test/obscura/spacy/real_model_test.exs --warnings-as-errors
(cd "$release" && MIX_ENV=dev mix hex.build)
archive="$release/obscura-0.5.2.tar"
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
