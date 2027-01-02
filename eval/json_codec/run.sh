#!/bin/sh
set -eu
out=${1:-eval/reports/json_codec}
mkdir -p "$out"
mix compile
for pair in 1 2 3 4 5 6 7 8; do
  if [ $((pair % 2)) -eq 1 ]; then
    order="Jason JSON"
  else
    order="JSON Jason"
  fi
  for workers in 1 4; do
    for codec in $order; do
      mix run --no-compile eval/json_codec/profile.exs "$codec" "$workers" "$out/$pair-$workers-$codec.json"
    done
  done
done
mix run --no-compile eval/json_codec/replay.exs "$out/replay.json"
python3 eval/json_codec/summary.py "$out"
