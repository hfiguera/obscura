#!/bin/sh
set -eu
out=${1:-eval/reports/mlx_soak}
seconds=${2:-300}
mkdir -p "$out"

run() {
  OBSCURA_REAL_MODEL_BACKEND="$1" mix run eval/mlx/soak.exs "$2" "$3" "$seconds" "$out/$1-$2-$3.json"
}

# One GPU, one VM at a time, reverse the order between pairs.
run emily balanced 1
run emlx balanced 1
run emlx balanced 4
run emily balanced 4
run emlx accurate 1
run emily accurate 1
run emily accurate 4
run emlx accurate 4
python3 -B eval/mlx/soak_summary.py "$out" "$seconds"
