#!/bin/sh
set -eu
: "${OBSCURA_PRIVACY_FILTER_CHECKPOINT:?Set the pinned OpenMed checkpoint directory}"
out=${1:-eval/reports/mlx_openmed}
mkdir -p "$out"

run() {
  echo "Starting $1 openmed_pii with $2 callers"
  OBSCURA_REAL_MODEL_BACKEND="$1" OBSCURA_PRIVACY_FILTER_BACKEND="$1" \
    mix run eval/mlx/compare.exs openmed_pii "$2" "$out/$1-openmed_pii-$2.json" sample
}

run emlx 1
run emily 1
run emily 4
run emlx 4
python3 -B eval/mlx/summary.py "$out" openmed_pii
