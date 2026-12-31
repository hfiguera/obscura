#!/usr/bin/env bash
# Run from the PR checkout. Arguments are the two prepared trees, sample and output directory.
set -e
umask 077
if [[ $# -ne 4 ]]; then
  echo "Expected tag checkout, main checkout, sample file and output directory" >&2
  exit 2
fi
export MIX_ENV=test ERL_FLAGS="+S 6:6" OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
root=$PWD
runner=$root/eval/release_candidate
tag=$(cd "$1" && pwd)
main=$(cd "$2" && pwd)
sample=$(realpath "$3")
mkdir -p "$4"
out=$(cd "$4" && pwd)

checkout() {
  unset OBSCURA_COMPATIBILITY_RUNTIME
  extra=()
  if [[ $1 == tag ]]; then
    cd "$tag"
    export OBSCURA_COMPATIBILITY_RUNTIME=1
    # v0.2.0 predates these evaluation modules and the public match_spans helper.
    extra=(-r "$root/tooling/obscura/eval/metrics.ex" -r "$root/tooling/obscura/eval/redaction_coverage.ex"
           -r "$root/tooling/obscura/eval/detection_error_analysis.ex")
  else
    cd "$main"
  fi
  git diff --quiet HEAD -- lib tooling mix.exs mix.lock
}

for v in tag main; do
  checkout "$v"
  mix run "$runner/run.exs" "$sample" "$out/$v.json"
  mix run "${extra[@]}" "$root/eval/detection_error_analysis/run.exs" --output "$out/detection_error_analysis-$v.json"
  mix run "${extra[@]}" "$root/eval/redaction_coverage/run.exs" --with-precision --output "$out/redaction_coverage-$v.json"
done

for profile in fast efficient balanced accurate; do
  for pair in 1 2 3 4; do
    order="tag main"
    if (( pair % 2 == 0 )); then order="main tag"; fi
    for v in $order; do
      checkout "$v"
      mix run "$root/eval/redaction_coverage/performance.exs" "$profile" 1 "$out/$profile-$v-$pair.json"
    done
  done
done

python3 -B "$runner/benchmarks.py" "$out" > "$out/benchmarks.json"
python3 -B "$runner/score.py" "$sample" "$out/tag.json" "$out/main.json" > "$out/holdout.json"
