#!/bin/sh
# Matched small runs to isolate the impact of retaining reusable MLX buffers.
set -eu
: "${OBSCURA_GLINER_NATIVE_MODEL_DIR:?Set the pinned native export directory}"
out=${1:-eval/reports/mlx_gliner/cache}
mkdir -p "$out"
unset OBSCURA_GLINER_NATIVE OBSCURA_GLINER_ORTEX OBSCURA_REAL_MODEL_BACKEND
unset OBSCURA_PRIVACY_FILTER_BACKEND OBSCURA_MLX_MODEL OBSCURA_EMLX_MODEL

run() {
  echo "Starting $1 with $2 callers and a $3 GiB cleanup threshold"
  OBSCURA_GLINER_NATIVE_BACKEND="$1" OBSCURA_GLINER_BENCH_CACHE_GIB="$3" \
    mix run eval/mlx/compare.exs hybrid_gliner_urchade "$2" "$out/$1-$2-$3.json" sample
}

run emlx 1 8
run emlx 1 48
run emily 1 48
run emily 1 8
run emily 4 8
run emily 4 48
run emlx 4 48
run emlx 4 8
