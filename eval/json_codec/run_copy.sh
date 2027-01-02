#!/bin/sh
set -eu
out=${1:-eval/reports/json_copy}
mkdir -p "$out/copy" "$out/default"
mix compile
for round in 1 2 3 4 5 6 7 8; do
  # Balance position and predecessor over each block of four rounds.
  case $((round % 4)) in
    1) order="Jason:copy JSON:copy JSON:default Jason:default" ;;
    2) order="JSON:copy Jason:default Jason:copy JSON:default" ;;
    3) order="Jason:default JSON:default JSON:copy Jason:copy" ;;
    0) order="JSON:default Jason:copy Jason:default JSON:copy" ;;
  esac
  for workers in 1 4; do
    for item in $order; do
      codec=${item%:*}
      mode=${item#*:}
      mix run --no-compile eval/json_codec/profile.exs "$codec" "$workers" "$out/$mode/$round-$workers-$codec.json" "$mode"
    done
  done
done
mix run --no-compile eval/json_codec/replay.exs "$out/replay.json" copy
mix run --no-compile eval/json_codec/batch.exs "$out/batch.json"
python3 eval/json_codec/copy_summary.py "$out"
