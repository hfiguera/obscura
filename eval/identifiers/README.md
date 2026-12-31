# Fast and Efficient identifier benchmark

Compared with Obscura 0.5.0 at `c1ce1049cce363638db650e7d70640cef5aa7b77`,
each profile recovered **311 exact matches** and fully covered **307 more
annotations**. Neither lost a previously exact match or exposed a previously
covered annotated byte. Each replaced nine more bytes outside annotations.

## Exact detection

We ran `Obscura.analyze/2` on the same 5,000 English synthetic documents
and 13,039 annotations from the [Gretel test split](../efficient/README.md).
The eight requested types were person, location, email, phone, US SSN,
credit card, IP address and date/time. A hit requires the correct type and
both UTF-8 byte offsets. Precision, recall and F1 are micro-averages.

| Profile | Precision | Recall | F1 | False positives |
| --- | ---: | ---: | ---: | ---: |
| Fast, baseline | 85.56% | 59.01% | 69.85% | 1,298 |
| Fast, new | 86.43% | 61.39% | 71.79% | 1,257 |
| Efficient, baseline | 68.91% | 73.66% | 71.20% | 4,333 |
| Efficient, new | 69.79% | 76.04% | 72.78% | 4,292 |

Both profiles had the same counts for the three changed recognizers.

| Type | Annotated | Exact before → after | False positives before → after |
| --- | ---: | ---: | ---: |
| Phone | 904 | 512 → 678 | 238 → 196 |
| US SSN | 1,660 | 976 → 1,121 | 21 → 22 |
| Email | 1,048 | 1,048 → 1,048 | 21 → 21 |

Gretel has no remaining email misses under this scoring policy. On eight
[separate handpicked cases](emails.exs), both profiles went from 0/8 to
8/8 exact email detections. These include apostrophes, accented and
decomposed characters, non-Latin domains and a Punycode suffix. They
check specific regressions and do not estimate general email recall.

We inspected format frequencies on the separate development split. That
split includes unusual three-three-three groupings labeled as SSNs.
The test split has appeared in earlier project evaluations. Treat these
numbers as regression evidence for this distribution. Labels can be
incomplete, especially for values outside the eight measured types.

## Default redaction

We separately ran `Obscura.redact/2` with each profile's default entities.
Coverage uses the union of source byte ranges in actual replacements,
regardless of which entity supplied the replacement. A partial match leaves
some of an annotation readable.

| Profile | Fully covered | Partially covered | Fully exposed | Newly protected bytes |
| --- | ---: | ---: | ---: | ---: |
| Fast | 7,772 → 8,079 | 352 → 311 | 4,915 → 4,649 | 3,533 |
| Efficient | 9,844 → 10,151 | 1,131 → 1,090 | 2,064 → 1,798 | 3,528 |

## Warm redaction latency

Measurements ran on an Apple M4 Max, macOS 27.2.1, Elixir 1.20.5 and
Erlang/OTP 29.2.1 with six schedulers. Both trees used the same offline
Efficient v1 assets and one native worker. No optional phone parser was
enabled. Each run used a fresh VM, one caller, 60 warmups and the full
5,000 documents in order. Four pairs alternated baseline and candidate
order. The table shows the median of each statistic across runs, in ms.
Model preparation, input parsing and scoring are outside the timer.
Both APIs ran with `include_text: false` and `telemetry: false`.

| Profile | Mean | p50 | p95 | Change in p95 |
| --- | ---: | ---: | ---: | ---: |
| Fast | 0.1844 → 0.1863 | 0.1613 → 0.1639 | 0.3464 → 0.3432 | -0.91% |
| Efficient | 0.6777 → 0.6881 | 0.6067 → 0.6163 | 1.2392 → 1.2591 | +1.61% |

See [the aggregate report](results.json) for individual timing runs and
counts. These measurements cover a single machine and request concurrency.

## Reproduce

Prepare the [Gretel files](../efficient/README.md#reproduce-accuracy) and
[Efficient assets](../../docs/efficient.md) once. Set the asset path to an
absolute directory shared by both checkouts. Use the baseline commit above
in a separate checkout. Fetch the locked dependencies and compile both
trees with `MIX_ENV=test mix compile`. Run from the candidate root with
Python 3.10 or newer and Bash.

```sh
export OBSCURA_EFFICIENT_ASSET_DIR=/absolute/path/to/efficient/v1
bash eval/identifiers/benchmark.sh /path/to/baseline .cache/identifiers/replay > .cache/identifier-replay.json
```

The runner checks the input SHA-256 against the original split manifest.
The comparison checks document IDs and ordering. Keep the intermediate
per-document offsets and timings in the ignored cache.
