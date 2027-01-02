#!/bin/sh
set -eu
: "${OBSCURA_GLINER_URCHADE_MODEL_DIR:?Set the pinned ONNX export directory}"
: "${OBSCURA_GLINER_NATIVE_MODEL_DIR:?Set the pinned native export directory}"
out=${1:-eval/reports/mlx_gliner}
mkdir -p "$out"
unset OBSCURA_GLINER_BENCH_CACHE_GIB OBSCURA_GLINER_NATIVE OBSCURA_GLINER_NATIVE_BACKEND OBSCURA_GLINER_ORTEX
unset OBSCURA_REAL_MODEL_BACKEND OBSCURA_PRIVACY_FILTER_BACKEND OBSCURA_MLX_MODEL OBSCURA_EMLX_MODEL

run() {
  echo "Starting $1 with $2 callers"
  if [ "$1" = ortex ]; then
    flag=OBSCURA_GLINER_ORTEX=1
  else
    flag=OBSCURA_GLINER_NATIVE_BACKEND=$1
  fi
  env "$flag" mix run eval/mlx/compare.exs hybrid_gliner_urchade "$2" "$out/$1-hybrid_gliner_urchade-$2.json"
}

run ortex 1
run emily 1
run emlx 1
run emlx 4
run emily 4
run ortex 4
python3 -B eval/mlx/gliner_summary.py "$out"
