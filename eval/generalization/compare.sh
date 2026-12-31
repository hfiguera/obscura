#!/usr/bin/env bash
# Run from this audit checkout, with the two offline trees prepared.
set -eo pipefail
umask 077
if [[ $# -ne 5 ]]; then
  echo "Expected phase (sample, development, timing), tag tree, main tree, sample, private output directory" >&2
  exit 2
fi
export MIX_ENV=test ERL_FLAGS="+S 6:6" OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
root=$PWD
tag=$(cd "$2" && pwd)
main=$(cd "$3" && pwd)
sample=$(realpath "$4")
mkdir -p "$5"
out=$(cd "$5" && pwd)

checkout() {
  unset OBSCURA_COMPATIBILITY_RUNTIME
  extra=()
  if [[ $1 == tag ]]; then
    cd "$tag"
    export OBSCURA_COMPATIBILITY_RUNTIME=1
    extra=(-r "$root/tooling/obscura/eval/metrics.ex" -r "$root/tooling/obscura/eval/redaction_coverage.ex"
           -r "$root/tooling/obscura/eval/detection_error_analysis.ex")
  else
    cd "$main"
  fi
  python3 -B - "$root/eval/generalization/manifest.json" "$1" "$(git rev-parse HEAD)" <<'PY'
import json, sys
manifest, key, head = sys.argv[1:]
if json.load(open(manifest))["revisions"][key] != head:
    raise SystemExit("Checkout differs from the frozen revision")
PY
  git diff --quiet HEAD -- lib tooling mix.exs mix.lock
}

case "$1" in
  sample)
    for v in tag main; do
      checkout "$v"
      mix run "$root/eval/generalization/run.exs" "$v" "$sample" "$out/$v.json"
    done
    ;;
  development)
    for v in tag main; do
      checkout "$v"
      mix run "${extra[@]}" "$root/eval/detection_error_analysis/run.exs" --output "$out/detection_error_analysis-$v.json"
      mix run "${extra[@]}" "$root/eval/redaction_coverage/run.exs" --with-precision --output "$out/redaction_coverage-$v.json"
    done
    ;;
  timing)
    for profile in fast efficient balanced accurate; do
      for pair in 1 2 3 4; do
        order="tag main"
        if ((pair % 2 == 0)); then order="main tag"; fi
        for v in $order; do
          checkout "$v"
          mix run "$root/eval/redaction_coverage/performance.exs" "$profile" 1 "$out/$profile-$v-$pair.json"
        done
      done
    done
    ;;
  *) echo "Unknown phase" >&2; exit 2 ;;
esac
