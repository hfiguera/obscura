#!/usr/bin/env bash
# Run from the review checkout after compiling both clean worktrees in MIX_ENV=test.
set -euo pipefail
umask 077
export MIX_ENV=test ERL_FLAGS="+S 6:6" OBSCURA_REAL_MODEL_BACKEND="${OBSCURA_REAL_MODEL_BACKEND:-emlx}"
runner=$PWD/eval/redaction_coverage/performance.exs
before=$(cd "$1" && pwd)
after=$(cd "$2" && pwd)
mkdir -p "$3"
out=$(cd "$3" && pwd)
heldout=$(realpath "$4")
shift 4
if [[ $# == 0 ]]; then set -- fast efficient balanced accurate; fi
for profile in "$@"; do
  for pair in 1 2; do
    order="before after"
    if [[ $pair == 2 ]]; then order="after before"; fi
    for version in $order; do
      tree=$after
      if [[ $version == before ]]; then tree=$before; fi
      (cd "$tree" && mix run --no-compile "$runner" "$profile" 1 "$out/$profile-$version-$pair.json" "$heldout")
    done
  done
done
