# Working on evaluation code

Run the evaluation commands from an Obscura checkout under `dev` or `test`.
The implementation lives in `tooling/obscura/eval/`. The Hex package and
production builds omit it. Existing callers can keep using the three entry
points below. The modules under each entry point are internal to the tooling.

## Running a compatibility benchmark

`Obscura.Eval.PresidioCompatibility.run/1` returns a report.
`write_report/1` selects a single run or a sweep and writes a JSON and
Markdown pair. Use the following map to find the code for a change.

| Change | Module under `PresidioCompatibility` |
| --- | --- |
| Resolve a product alias, choose entities or check model opt-in | `Profiles` |
| Load and select samples, capture timings and fingerprint predictions | `Samples` |
| Build a serving or configure recognizers | `ServingBuilder`, `AnalyzerOptions`, `NEROptions`, `GLiNEROptions` |
| Generate candidate settings and evaluate them | `Candidates`, `GLiNEROptions`, `Sweeps` |
| Rank rows, apply constraints or calculate deltas | `PolicySelection` |
| Describe models, limitations, skipped runs and results | `ModelMetadata`, `ProfileDescriptions`, `ReportBuilder` |

Sweeps reuse the same selected samples and serving for every candidate.
Preserve candidate order when changing the search space. It breaks ties and
determines the fallback baseline for policy deltas. The selected metrics
belong at the top of the report. Summary rows omit the full metrics map.
The original scalar threshold sweep omits the `mode` field.

## Scoring predictions

`Obscura.Eval.Metrics.score/4` separates unsupported expected spans before
matching. `SpanMatching` consumes predictions one to one, matching exact
spans first, then offset mismatches, then wrong entity types. `Overlap`
calculates intersection over union and optional adjacent-span normalization
separately. `Statistics` calculates ratios and latency summaries.

`ErrorAnalysis` groups mistakes by entity, signature and model label.
`ErrorDetails` produces diagnostic rows. `score_results/3` scores each
sample once. `Aggregation` uses those scores for both the overall and
per-template totals, retaining the original handling of missing stage timings.

The historical comparison scripts in `eval/generalization/` and
`eval/release_candidate/` load the current scoring code into an older
checkout. Both use `eval/load_comparison.exs` to compile the helpers under
`metrics/`, the current scorer and its consumers together. This keeps the
report modules from resolving calls against the historical scorer.

## Promoting and verifying reports

`Obscura.Eval.AuthoritativeManifest` coordinates promotion and manifest
updates. `Validation` checks report contents and evidence. `Repetitions`
checks that repeated runs are comparable. `Entries` builds the manifest
records and destination paths. `Reports` reads and writes the report
pairs, normalizes Markdown and computes hashes. Verification resolves
stored paths relative to the manifest and checks both files.

## Local checks

```sh
mix test test/obscura/eval
mix obscura.eval --compatibility --dataset generated_small --profile fast --limit 5
mix obscura.benchmarks.verify
```

These checks use the existing fixtures and datasets without downloading
models or promoting reports. A skipped model run provides no accuracy
evidence. See [CI and model validation](ci-and-model-validation.md) for
controlled runs.
