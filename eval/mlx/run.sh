#!/bin/sh
set -eu
out=${1:-.cache/benchmarks/mlx_comparison}
mkdir -p "$out"

run() {
  echo "Starting $1 $2 with $3 callers"
  OBSCURA_REAL_MODEL_BACKEND="$1" mix run eval/mlx/compare.exs "$2" "$3" "$out/$1-$2-$3.json"
}

run emlx balanced 1
run emlx balanced 4
run emlx accurate 1
run emlx accurate 4

python3 -B eval/mlx/summary.py "$out"
