#!/usr/bin/env bash
# From the candidate tree, pass the baseline checkout and a private output directory.
set -euo pipefail
umask 077
export MIX_ENV=test ERL_FLAGS="+S 6:6" OBSCURA_REAL_MODEL_BACKEND="${OBSCURA_REAL_MODEL_BACKEND:-emlx}"
before=$(cd "$1" && pwd)
after=$PWD
mkdir -p "$2"
out=$(cd "$2" && pwd)
for profile in fast efficient balanced accurate; do
  for pair in 1 2; do
    order="before after"
    if [[ $pair == 2 ]]; then order="after before"; fi
    for version in $order; do
      tree=$after
      if [[ $version == before ]]; then tree=$before; fi
      (cd "$tree" && mix run eval/redaction_coverage/performance.exs "$profile" 1 "$out/$profile-$version-$pair.json")
    done
  done
done
