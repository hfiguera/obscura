#!/usr/bin/env bash
# Run from the candidate checkout with both trees compiled in MIX_ENV=test.
set -euo pipefail
umask 077
export MIX_ENV=test ERL_FLAGS="+S 6:6"
before=$(cd "$1" && pwd)
after=$PWD
mkdir -p "$2"
out=$(cd "$2" && pwd)
input="$after/.cache/efficient/gretel/heldout.json"
runner="$after/eval/identifiers/run.exs"

for profile in fast efficient; do
  for pair in 0 1 2 3 4; do
    order="before after"
    if (( pair > 0 && pair % 2 == 0 )); then order="after before"; fi
    for version in $order; do
      tree=$after
      if [[ $version == before ]]; then tree=$before; fi
      if [[ $pair == 0 ]]; then
        mode=accuracy
        name="$version-$profile"
      else
        mode=time
        name="$version-$profile-$pair"
      fi
      (cd "$tree" && mix run --no-compile "$runner" "$mode" "$profile" "$input" "$out/$name.json")
    done
  done
done
python3 -B eval/identifiers/compare.py "$input" "$out" --time
