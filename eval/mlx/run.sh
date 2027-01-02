#!/bin/sh
set -eu
out=${1:-.cache/benchmarks/mlx_comparison}
mkdir -p "$out"

export OBSCURA_REAL_MODEL_BACKEND=emlx

run() {
  echo "Starting emlx $1 with $2 callers"
  mix run eval/mlx/compare.exs "$1" "$2" "$out/emlx-$1-$2.json"
}

run balanced 1
run balanced 4
run accurate 1
run accurate 4

python3 -B eval/mlx/summary.py "$out"
