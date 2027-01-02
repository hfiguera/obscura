#!/bin/sh
set -eu
out=${1:-.cache/benchmarks/mlx_soak}
seconds=${2:-300}
mkdir -p "$out"

export OBSCURA_REAL_MODEL_BACKEND=emlx

run() {
  mix run eval/mlx/soak.exs "$1" "$2" "$seconds" "$out/emlx-$1-$2.json"
}

run balanced 1
run balanced 4
run accurate 1
run accurate 4
python3 -B eval/mlx/soak_summary.py "$out" "$seconds"
