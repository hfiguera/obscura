#!/bin/sh
set -eu
out=${1:-eval/reports/efficient_soak}
revision=$(git rev-parse "${2:-23156c0b4212686f9be386fde4203f0615f5b700}^{commit}")
mkdir -p "$out"
mix compile --warnings-as-errors
for pair in before-1 after-1 after-4 before-4; do
  mix run --no-compile eval/json_codec/soak.exs "${pair%-*}" "${pair#*-}" "$out/$pair.json" "$revision" 300 10 10
done
mix run --no-compile eval/json_codec/retained_results.exs "$revision" "$out/retention.json"
python3 eval/json_codec/soak_summary.py "$out"
