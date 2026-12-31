# Hybrid phone benchmark

See [shared deterministic scanning](DETERMINISTIC.md) for the four-dataset
comparison against `7db7b91`. The [hybrid scanner comparison](SHARED.md)
covers the earlier changes against `3065a3b`.

For the follow-up comparison against the first hybrid implementation,
see [optimization results and profiling](OPTIMIZATION.md). The timings
on this page describe the original implementation at `fadb926`.

Enabling [hybrid detection](../../docs/recognizers.md#hybrid-mode) recovered
105 exact phone spans and lost none against branch commit
`1c381b4af983772461b2bf90d497a0ed31f9c77b`. Fast and Efficient produced
identical phone spans. Presidio ran on the same 7,648 documents.

**Keep this opt-in.** Gretel accounts for 104 of the 105 gains. The other
three datasets together had just five missed phones at baseline. Their
pooled F1 moved from 88.31% to 88.46%. Nemotron already had 100% recall
and retained all 85 false positives. A fallback that preserves existing
hits will have limited effect on errors like these. We used the separate
Gretel development split to check the rules. The evaluation sets have
appeared in prior project benchmarks. Measure your own mix of regions,
languages and number formats before enabling the fallback.

## Exact phone detection

| Dataset | Documents | Phones | Branch F1 | Hybrid F1 | Presidio F1 | Exact gains |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Gretel held out | 5,000 | 904 | 76.27% | 84.40% | 57.54% | 104 |
| Generated large, held-out templates | 648 | 122 | 99.17% | 99.17% | 75.51% | 0 |
| Nemotron PII test subset | 500 | 131 | 75.50% | 75.50% | 62.65% | 0 |
| Synth dataset v2 | 1,500 | 92 | 98.34% | 98.90% | 61.45% | 1 |
| Pooled | 7,648 | 1,249 | 79.91% | 85.59% | 59.45% | 105 |

| Detector | Precision | Recall | Exact | False positives | Missed |
| --- | ---: | ---: | ---: | ---: | ---: |
| Branch | 78.37% | 81.51% | 1,018 | 281 | 231 |
| Hybrid | 81.67% | 89.91% | 1,123 | 252 | 126 |
| Presidio | 47.85% | 78.46% | 980 | 1,068 | 269 |

An exact hit matches both UTF-8 byte offsets of a labeled phone in one
document. We deduplicate identical spans, convert Presidio's character
indices to bytes and pool counts across documents. A truncated phone
counts as both a false positive and a miss. Extending such hits can
reduce false positives even when the detector keeps existing coverage.
Labels may omit valid phones.

The union of detected phone ranges covered 1,018 → 1,123 labels fully,
40 → 10 partially and 191 → 116 in no part. Hybrid covered 995 more
annotated bytes, lost zero and added 19 bytes outside phone labels.
Presidio covered 989 fully, 23 partially and missed 237 entirely.
These figures describe detection coverage. Final redaction also depends
on overlapping entities, allow lists and operators.

## Warm analysis latency

| Pooled job | Mean | p50 | p95 | Change in mean | Change in p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Phone only | 27.64 → 46.07 | 28.06 → 31.73 | 67.75 → 128.54 | +66.7% | +89.7% |
| Fast | 135.77 → 167.77 | 110.02 → 120.87 | 311.29 → 489.67 | +23.6% | +57.3% |
| Efficient | 611.19 → 648.60 | 495.21 → 521.31 | 1,383.65 → 1,470.71 | +6.1% | +6.3% |
| Presidio phone only | 460.02 | 379.25 | 1,165.71 | — | — |
| Presidio engine | 8,288.54 | 6,420.25 | 20,557.04 | — | — |

| Mean by dataset | Fast, branch → hybrid | Efficient, branch → hybrid | Presidio engine |
| --- | ---: | ---: | ---: |
| Gretel | 137.31 → 188.89 | 627.89 → 683.68 | 8,601.40 |
| Generated large | 62.22 → 62.82 | 308.85 → 314.63 | 3,619.97 |
| Nemotron | 361.13 → 352.38 | 1,637.43 → 1,650.23 | 24,765.56 |
| Synth v2 | 79.20 → 91.55 | 335.86 → 336.07 | 3,777.90 |

The tables use microseconds per document. We took the median of each
run statistic. Pooled percentiles use all documents in a run. See the
[aggregate results](results.json) for individual means and all percentiles.
One caller ran 40 warmups per dataset and job, then processed every document
in order. Four Obscura pairs alternated which version ran first, using
fresh VMs. Presidio ran three times with fresh engines in one Python
process. Load, setup, offset conversion and scoring were outside the timer.
These single-machine results do not measure concurrent throughput.

The isolated job calls each phone recognizer directly. The full jobs
request person, location, email, phone, US SSN, credit card, IP address
and date/time from `Obscura.analyze/2` or `AnalyzerEngine.analyze`.
Only phone quality is scored. We check that the phone spans agree across
jobs and repetitions for each version. Fast runs deterministic rules,
Efficient adds native spaCy and Presidio runs its configured Python NLP
pipeline. Compare isolated costs when evaluating the phone algorithms.

- Apple M4 Max, macOS 27.2.1, Elixir 1.20.5, OTP 29.2.1, six schedulers,
  Efficient v1 offline assets, one native worker, `include_text: false`,
  `telemetry: false`.
- Obscura hybrid uses `ex_phone_number` 0.4.12 on unresolved candidates
  with the adapter's ten default regions. The branch uses no parser.
- Local Presidio commit `a4ed7289a0c0d2b5d5042951af1cb8c55681d6dd`,
  phonenumbers 9.0.34, spaCy 3.8.13, en_core_web_lg 3.8.0, offline
  tldextract. Presidio scans whole documents with its eight default
  regions and leniency 1. Obscura's list also includes Japan and China.
  This compares default regional policies. It is an engineering experiment
  outside the release benchmark manifest.

## Reproduce

Prepare [Gretel](../efficient/README.md#reproduce-accuracy),
[the Nemotron subset](../pplx_pii/prepare_nemotron.py),
[Efficient assets](../../docs/efficient.md) and the
[Python environment](../presidio_adapter/README.md#authoritative-python-environment).
The other datasets are in the repository. Place the Presidio revision above
in `inspiration/presidio`. Use a separate checkout at the branch commit
above. Fetch locked dependencies and run `MIX_ENV=test mix compile` in
both trees. From the candidate root, use Python 3.10 or newer.

```sh
export BASELINE=/absolute/path/to/baseline
export OBSCURA_EFFICIENT_ASSET_DIR=/absolute/path/to/efficient/v1
export OBSCURA_SPACY_BINARY="$OBSCURA_EFFICIENT_ASSET_DIR/obscura-spacy-cpu"
export OBSCURA_SPACY_MODEL_DIR="$OBSCURA_EFFICIENT_ASSET_DIR/model"
export PYTHONPATH="$PWD/inspiration/presidio/presidio-analyzer"
.presidio-authoritative-venv/bin/python -B eval/phone_hybrid/bench.py presidio-1 presidio-2 presidio-3
python3 -B eval/phone_hybrid/bench.py base-1 hybrid-1 hybrid-2 base-2 base-3 hybrid-3 hybrid-4 base-4
python3 -B eval/phone_hybrid/score.py > .cache/phone-hybrid/summary.json
```

The loader verifies the selection hashes. The scorer checks a shared digest
of the ordered texts and labels. Keep per-document offsets and timings
private in the ignored cache. Only the aggregate report belongs in Git.
