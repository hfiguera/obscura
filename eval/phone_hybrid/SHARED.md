# Shared phone scanning and regional validation

We compared commit `3065a3b4dd59e8b0552c3f672ee6083d2fb3a5a2` with the
new implementation. The benchmark uses the [same four datasets](README.md#exact-phone-detection)
and [paired protocol](OPTIMIZATION.md#warm-latency) as the previous comparison.
We reran both versions with hybrid enabled and disabled. The previous report
has its own timing baseline.

## What changed

- Hybrid uses a single regex scan after the existing numeric prefilter.
  Independent captures preserve overlapping matches across rules. Each
  rule still skips its own overlapping hits before validation. This keeps
  the original match priority, source offsets and explanation patterns.
  Default deterministic and caller-supplied parsers retain their own scans.
- A lazy, VM-wide table stores compiled numbering rules derived from the
  installed `ex_phone_number` 0.4.12 metadata. It contains no input text,
  phone numbers or caller options. The table covers all 245 supported
  regions. Another dependency version, unavailable metadata or a busy
  initialization lock falls back to the original parser checks.
- A regional attempt is unnecessary if the digits cannot satisfy the
  general numbering pattern of any territory sharing the calling code.
  We consider both the original and prefix-stripped digits and retain
  ambiguous international prefixes, country codes and rewrite rules.
  Surviving candidates go through the original parser in the original
  order. The dependency resolves the destination territory. Compiled
  general and type patterns check validity for supported numbers.
  Significant leading zeros and unknown destinations use the library's
  validity function.

## Accuracy and latency by dataset

| Dataset | Documents | Phones | Hybrid F1, both | Phone mean | Fast mean | Fast p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Gretel | 5,000 | 904 | 84.40% | 41.06 → 24.52 | 151.69 → 135.12 | 288.27 → 261.48 |
| Generated large | 648 | 122 | 99.17% | 7.54 → 6.04 | 63.54 → 60.85 | 150.71 → 138.60 |
| Nemotron | 500 | 131 | 75.50% | 51.49 → 25.14 | 363.62 → 341.68 | 803.33 → 760.89 |
| Synth v2 | 1,500 | 92 | 98.90% | 10.25 → 3.87 | 89.02 → 63.83 | 198.69 → 135.33 |

Each arrow shows previous → optimized hybrid latency in microseconds per
document. Across 7,648 documents and 1,249 labeled phones, both versions
returned 1,123 exact hits, 252 false positives and 126 misses for 85.59%
F1. The deterministic runs both scored 79.91% F1. No phone span changed.

The scorer compares ordered phone offsets for each document across every
run and job, separately for each policy. It fails on any change, including
one that leaves F1 unchanged. Only phone accuracy is scored. The full
jobs request eight entity types. We also compared full recognizer results
including explanations on 4,704 generated cases and checked the regional
filter and validity logic against the dependency using its own examples,
prefix variants and generated digit strings.

## Pooled warm latency

| Job | Previous hybrid | New hybrid | Change | Previous off | New off |
| --- | ---: | ---: | ---: | ---: | ---: |
| Phone recognizer mean | 33.16 | 18.96 | -42.8% | 25.49 | 23.37 |
| Phone recognizer p95 | 79.67 | 50.79 | -36.2% | 63.04 | 59.23 |
| Fast mean | 146.72 | 128.51 | -12.4% | 138.08 | 128.62 |
| Fast p95 | 357.27 | 313.04 | -12.4% | 314.81 | 271.44 |
| Fast worker mean | 179.40 | 137.19 | -23.5% | 159.98 | 149.28 |
| Fast worker p95 | 379.25 | 311.69 | -17.8% | 325.17 | 311.27 |
| Efficient mean | 614.48 | 595.89 | -3.0% | 603.95 | 580.92 |
| Efficient p95 | 1,400.13 | 1,358.08 | -3.0% | 1,382.48 | 1,314.46 |

All times are in microseconds per document. The before and after columns
use the median of the four run statistics. Each job warms up on 40 texts
per dataset. The Fast worker receives one document at a time, with message
transfer excluded from timing. The ordinary Fast job also retains the
dataset and accumulated results on its heap. Compare the same job across
versions. These timings cover one Apple M4 Max and one caller. The first
metadata load and concurrent throughput are outside the warm comparison.

Fast mean latency with hybrid enabled fell in all four rounds. The final
mean was within 0.11 µs of the new deterministic run. Fast p95 still cost
41.60 µs more than deterministic (+15.3%). The deterministic timings also
varied, so the measured improvements apply to these runs. Efficient was
3.0% faster with hybrid enabled than the previous hybrid version, and
2.6% slower than the new version with hybrid off.

## Profiling and first use

The shared scan ran on the same 5,525 documents and considered the same
9,376 numeric spans. The original and optimized versions both sent 124
candidates to validation. Regional parse attempts fell from 424 to 277
and regex compilations during the warmed phone pass fell from 10,752 to
7,275. The compiled validity check delegated 69 attempts back to the
dependency. The counters were collected separately from timing.

Two short requests that require parsing on every call took 164.43 → 146.14
µs for the international example and 308.91 → 166.05 µs for the national
example. These are medians of four run means after 50 warmups and 1,000
measured calls per example per run. They illustrate the cost of regional
retries. The size of the benefit will depend on the caller's region list.

The first load of the regional table took a median **12.05 ms** across
five fresh VMs (11.86–12.93 ms), measured separately from VM startup.
Short-lived processes that start a new VM for each job may pay that
cost frequently. The default deterministic path leaves the table unloaded.

## Reproduce

Use the [original environment](README.md#reproduce) with `BASELINE` set to
a separate checkout of `3065a3b`. Compile both checkouts with `MIX_ENV=test`
and run from the candidate root. Presidio is unchanged and outside this
comparison.

```sh
export MIX_ENV=test ERL_FLAGS="+S 6:6"
python3 -B eval/phone_hybrid/optimize.py --shared > .cache/phone-comparison.json
```

Add `--score-only` to reuse the private per-document cache. The [aggregate
report](shared.json) stores the input hash, execution order, accuracy and
timing results. Dataset latency arrays contain mean and p95 in that order.
For the separate validation stress cases and function call counts, use
[the profiling command](OPTIMIZATION.md#reproduce) with the same baseline.
Measure the initial table load in a fresh VM for each sample.

```sh
mix run --no-compile -e 'IO.inspect(elem(:timer.tc(&Obscura.Recognizer.Phone.RegionPlans.load/0), 0))'
```
