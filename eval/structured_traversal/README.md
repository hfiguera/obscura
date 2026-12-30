# Structured traversal benchmark

This local comparison uses `main` at `79717fa` as the baseline. It measures
how traversal scales with collection width. It does not measure detection
accuracy or predict the latency of a particular application.

## Results

Median elapsed time in milliseconds for the same inputs on an Apple M4 Max,
macOS 27.2.1, Elixir 1.20.5 and OTP 29.2.1. The [full results](results.csv)
include intermediate widths, microseconds and process reductions.

| Workload | Entries | Main (ms) | Branch (ms) | Speedup |
| --- | ---: | ---: | ---: | ---: |
| Redact integer list | 16,000 | 284.990 | 0.417 | 684× |
| Replace every keyword value | 16,000 | 608.935 | 1.605 | 379× |
| Redact one password per map entry | 16,000 | 285.642 | 3.895 | 73× |
| Restore integer list | 16,000 | 305.827 | 0.243 | 1,261× |
| Restore integer keyword values | 16,000 | 300.293 | 0.477 | 630× |
| Detect and replace two emails per string | 1,000 | 67.349 | 61.321 | 1.10× |

The integer inputs isolate collection assembly. Restoration in these rows
does no token lookups. The keyword and map redaction workloads emit one
item per entry. The last row includes the default Fast recognizers and
2,000 replacements. Detection accounts for much of that workload, so
the large gains on integer lists do not carry over to text-heavy requests.

Doubling the integer list from 8,000 to 16,000 entries raised median
redaction time from 61.28 to 284.99 ms on main and from 0.20 to 0.42 ms
on the branch. The old traversal copied the accumulated list for each
sibling. The branch prepends entries and restores their order once per
container. It also builds paths in reverse, materializing root-first
paths for reported items and protocol calls.

## Reproduce

Use separate checkouts with matching Elixir, OTP and dependencies. Run
from the branch root and point `base` at a clean checkout of `79717fa`.
Both checkouts use the same [benchmark script](run.exs).

```sh
export MIX_ENV=test
base=/path/to/main-checkout
script="$PWD/eval/structured_traversal/run.exs"
out=$(mktemp -d)
(cd "$base" && mix run "$script" "$out/main1.csv")
mix run "$script" "$out/branch1.csv"
mix run "$script" "$out/branch2.csv"
(cd "$base" && mix run "$script" "$out/main2.csv")
```

Each run warms up once per workload and width, then records five calls.
Each sample runs in a fresh process. Timing excludes input generation,
process startup, validation and file output. Calls run sequentially with
telemetry disabled. The script checks results after each call, including
replacement counts, order and offsets where applicable. Pool the ten
samples per revision, workload and width. Take the median of each metric
and divide main's median time by the branch's median time for speedup.

The [regression tests](../../test/obscura/structured/traversal_test.exs)
use BEAM process reductions as a work estimate. Growing from 1,000 to
8,000 entries must cost less than 16 times as many reductions on the
five traversal controls. This allows for garbage collection and avoids
wall-clock thresholds on shared CI.

## Additional checks against main

A separate replay wrapped all 2,648 frozen documents first in a list,
then in maps containing derived structs and keyword lists with duplicate
keys, a protected password and a dropped ID. The complete redaction
results matched main, including 3,909 items in the plain list and 11,853
in the nested case. Structured analysis returned the same items as
redaction. A separate 2,000-row keyword workload assigned 4,000 tokens
with repeated values and restored the original input on both revisions.

Another 2,728 comparisons matched main for zero to four layers of list,
keyword, map and derived struct wrappers. They covered both values of
`preserve_structs` and `dry_run`, with `max_depth` set to 2 or 20.
