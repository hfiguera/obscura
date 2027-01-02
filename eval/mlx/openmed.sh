#!/bin/sh
set -eu
: "${OBSCURA_PRIVACY_FILTER_CHECKPOINT:?Set the pinned OpenMed checkpoint directory}"
out=${1:-.cache/benchmarks/mlx_openmed}
mkdir -p "$out"

export OBSCURA_REAL_MODEL_BACKEND=emlx
export OBSCURA_PRIVACY_FILTER_BACKEND=emlx

run() {
  echo "Starting emlx openmed_pii with $1 callers"
  mix run eval/mlx/compare.exs openmed_pii "$1" "$out/emlx-openmed_pii-$1.json" sample
}

run 1
run 4
python3 -B eval/mlx/summary.py "$out" openmed_pii
