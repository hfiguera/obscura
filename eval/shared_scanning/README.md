# Shared scanning in Fast and Efficient

Compared with `a5dd40c0773c63666125258d0871ac1d04893ed7`, mean analysis
latency fell **17.3% for Fast** and **8.1% for Efficient**. Both profiles
returned the same ordered results as their own baseline for all 7,648
documents in all six pairs. Every candidate run had a lower pooled mean
than every baseline run for the same profile.

See the [name and postal reuse comparison](REUSE.md) for the next
experiment using this implementation as the baseline.

## Latency

Microseconds per document, before → after. The change columns show
relative reductions. Pooled statistics weight each document equally.

| Profile | Mean | Reduction | p50 | p95 | Reduction in p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 195.97 → 162.00 | 17.3% | 138.00 → 110.98 | 620.60 → 501.19 | 19.2% |
| Efficient | 701.81 → 644.73 | 8.1% | 537.71 → 494.50 | 1,827.73 → 1,757.48 | 3.8% |

| Dataset | Profile | Mean | Reduction | p95 | Reduction in p95 |
| --- | --- | ---: | ---: | ---: | ---: |
| Gretel | Fast | 212.15 → 181.54 | 14.4% | 707.75 → 683.77 | 3.4% |
| Gretel | Efficient | 715.64 → 671.61 | 6.2% | 1,707.00 → 1,684.38 | 1.3% |
| Generated large | Fast | 124.61 → 83.73 | 32.8% | 272.75 → 194.90 | 28.5% |
| Generated large | Efficient | 378.72 → 342.84 | 9.5% | 637.00 → 576.31 | 9.5% |
| Nemotron | Fast | 435.40 → 353.52 | 18.8% | 979.98 → 771.58 | 21.3% |
| Nemotron | Efficient | 1,881.05 → 1,691.67 | 10.1% | 4,087.44 → 3,762.38 | 8.0% |
| Synth v2 | Fast | 92.15 → 66.28 | 28.1% | 156.31 → 127.31 | 18.6% |
| Synth v2 | Efficient | 387.01 → 341.24 | 11.8% | 712.06 → 665.62 | 6.5% |

## Exact detection

Each F1 score applies to both builds. A true positive needs an exact
entity type and both UTF-8 byte offsets. The scorer deduplicates identical
triples within a document and pools counts across documents.

| Dataset | Documents | Supported annotations | Fast F1 | Efficient F1 |
| --- | ---: | ---: | ---: | ---: |
| Gretel | 5,000 | 13,039 | 69.66% | 71.11% |
| Generated large | 648 | 1,971 | 68.68% | 72.53% |
| Nemotron | 500 | 2,715 | 54.48% | 62.75% |
| Synth v2 | 1,500 | 2,692 | 63.94% | 67.94% |
| Pooled | 7,648 | 20,417 | 67.01% | 69.84% |

The benchmark requests all 14 supported types and scores every prediction.
Only annotations within those types enter the denominator for recall.
Some datasets label fewer types. In particular, the prepared Gretel split
labels eight. An otherwise correct prediction without a label counts as a
false positive. These scores measure regression on fixed inputs and are
sensitive to annotation coverage.

The runner also compares a digest of each complete ordered result list,
including duplicate spans, scores, metadata and extra coverage ranges.
A mismatch fails the run even when F1 is unchanged. A separate direct
check enabled text and explanations on the three changed recognizers.
Their results matched on the four datasets and 6,150 generated variations
of postal, travel and IP inputs with different case, punctuation and Unicode.

## Implementation and method

Location and street address each search for required literals together,
then run the applicable rules in their original order on the original
text. Unconditional postal extraction stays active. The IP recognizer
checks for three periods or the structure of two IPv6 colons before
running the corresponding regex and address validator.

A separate count of `Regex.scan/3` calls across these documents fell from
130,016 to 36,685 for Location, 172,347 to 38,963 for Street Address and
15,296 to 3,285 for IP Address. This count excludes the new binary searches
and boolean checks. The latency measurements include them.

Each of six pairs alternated build order, using a fresh VM per build on
an Apple M4 Max with six schedulers and one caller. Each profile warmed up
on 60 documents per dataset. Only `Obscura.analyze/2` was timed, with
`include_text: false`, `telemetry: false` and the default deterministic
phone policy. Efficient used one offline native spaCy worker. The tables
show the median of each statistic across rounds. Each round pools the
individual durations before computing percentiles. These measurements
cover warm analysis only. Cold start, concurrency and redaction may differ.

## Reproduce

Prepare [Gretel](../efficient/README.md#reproduce-accuracy), the
[Nemotron subset](../pplx_pii/prepare_nemotron.py) and
[Efficient assets](../../docs/efficient.md). Compile the baseline and
candidate checkouts separately with `MIX_ENV=test mix compile`. From the
candidate checkout run the following with Python 3.10 or newer.

```sh
export BASELINE=/absolute/path/to/a5dd40c
export OBSCURA_EFFICIENT_ASSET_DIR=/absolute/path/to/efficient/v1
export OBSCURA_SPACY_BINARY="$OBSCURA_EFFICIENT_ASSET_DIR/obscura-spacy-cpu"
export OBSCURA_SPACY_MODEL_DIR="$OBSCURA_EFFICIENT_ASSET_DIR/model"
python3 -B eval/shared_scanning/bench.py > .cache/shared-scanning.json
```

Use `--score-only` to verify cached runs. Keep document-level offsets,
digests and durations private under `.cache/full-scanning`. The
[aggregate results](results.json) include the ordered input hash,
entity list, trial order, per-run means and exact detection counts.
