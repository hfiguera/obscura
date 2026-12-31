# Reducing the cost of hybrid phone detection

We compared commit `fadb92636580893b9272ec70a802ba7cb8453fbb` with the
optimized implementation on the [same four datasets](README.md#exact-phone-detection).
Both versions ran with and without `phone_parser: :hybrid`. The benchmark
checks every document's ordered phone offsets across runs, the isolated
recognizer, both Fast workloads and Efficient. It fails on any difference
within a policy. There were zero differences. Both hybrid builds scored
85.59% exact phone F1 with 1,123 exact matches, 252 false positives and
126 misses. Both deterministic builds scored 79.91%. See the
[aggregate report](optimization.json).

## Bottlenecks

The first pass through the phone rules remained the same. The hybrid pass
ran on 5,525 documents with 9,376 candidate spans. The table counts calls
in one warmed pass through all 7,648 documents using the phone recognizer.
The counters ran separately from timing.

| Operation | Before | After |
| --- | ---: | ---: |
| Shared phone context check | 7,764 | 3,381 |
| Regex compilation across the recognizer and its dependencies | 20,181 | 10,752 |
| Candidates sent to regional validation | 124 | 124 |
| Regional parse attempts | 424 | 424 |

1. **Context checks.** The fallback used to inspect nearby words even for
   dates and structured IDs. It now checks those shapes against the main
   number first. It reads the trailing context only when a field boundary
   allows a trailing label. The extension and label regexes compile once.
2. **Regional parsing.** A national number can require several regional
   attempts. The parser builds temporary regexes during parsing and
   validation. We kept the regions, their order and the validity rules.
3. **Garbage collection.** The caller in the original benchmark retains
   the inputs and accumulated results. In diagnostic runs some calls
   incurred much larger collection costs on this heap. An early version
   that only reduced context work had inconsistent results on this workload.
   The final version uses one short-lived monitored BEAM process per
   candidate reaching regional validation. It passes just the candidate
   and regions, waits for the result and keeps no shared cache of numbers.

## Warm latency

| Job | Before, off | Before, hybrid | Optimized, off | Optimized, hybrid | Hybrid change |
| --- | ---: | ---: | ---: | ---: | ---: |
| Phone only mean | 25.08 | 37.45 | 24.90 | 32.90 | -12.1% |
| Phone only p95 | 62.69 | 90.08 | 62.98 | 78.12 | -13.3% |
| Fast mean | 131.27 | 150.25 | 135.26 | 146.62 | -2.4% |
| Fast p95 | 294.12 | 356.73 | 291.83 | 359.62 | +0.8% |
| Fast worker mean | 146.27 | 178.62 | 168.43 | 174.01 | -2.6% |
| Fast worker p95 | 306.46 | 385.29 | 335.21 | 374.38 | -2.8% |
| Efficient mean | 598.61 | 621.74 | 579.69 | 613.48 | -1.3% |
| Efficient p95 | 1,368.25 | 1,417.71 | 1,310.48 | 1,401.85 | -1.1% |

All timings are microseconds per document. The harness ran four rounds,
rotating the four configurations through all four positions. Each ran in a
fresh VM on the [original test machine](README.md#warm-analysis-latency).
We report the median of the run means and of the run p95s. Each job warms
up on 40 documents per dataset. The Fast worker job additionally runs the
same analyzer in a process that receives one document at a time and holds
no accumulated results. Its timer excludes message transfer to and from the
benchmark driver. Use the same row for both sides of a comparison.

The clearest gain was in the isolated recognizer. Mean Fast latency
improved in each pair, but the full Fast p95 was essentially flat.
The extra mean latency of turning on hybrid was 18.98 µs before and
11.36 µs after. This difference is sensitive to the deterministic timings.
For example, the new Fast runs with hybrid off ranged from 130.71 to
157.35 µs. Compare the hybrid columns directly to estimate the end-to-end
improvement. Use these paired measurements for this change, since the
original benchmark observed a different baseline.

### Parser-heavy inputs

We repeated two short Fast requests that require regional parsing on every
call. Each ran 50 warmups followed by 1,000 calls in a small process.
The median of four run means was 162.21 → 159.97 µs for the international
number and 301.36 → 311.87 µs for the national number. The latter was
3.5% slower. Process creation can cost more than it saves on a small heap,
and national candidates may still require many regional attempts. Treat these
as two stress cases. Regional workloads may differ.

## Reproduce

Follow the [original setup](README.md#reproduce) for the Obscura checkouts,
datasets and native assets. Point `BASELINE` at a separately compiled
`fadb926` checkout. Presidio is unchanged and is outside this comparison.

```sh
export MIX_ENV=test ERL_FLAGS="+S 6:6"
python3 -B eval/phone_hybrid/optimize.py > .cache/phone-comparison.json
```

To count calls and exercise two inputs that require validation on every
request, run the following from the candidate root. Use `--score-only` on
the Python command above to rescore cached timings without rerunning them.

```sh
profile="$PWD/eval/phone_hybrid/profile.exs"
for tree in "$BASELINE" "$PWD"; do
  mix run --no-compile eval/phone_hybrid/run.exs export .cache/efficient/gretel/heldout.json |
    (cd "$tree" && elixir -pa '_build/test/lib/*/ebin' \
      -e 'Application.ensure_all_started(:obscura); Code.require_file(hd(System.argv()))' "$profile")
done
```
