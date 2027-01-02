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

### Loading JSON batches

`PresidioResearchLoader` decodes snapshots with `strings: :copy` so that a
selected sample can outlive the source file buffer. Use the same option
when a runner keeps a decoded batch across profiles or passes it to a Task.
For a small subset of a large file, copying only the selected texts can
avoid allocating copies of the discarded rows. Keep the same input
ownership policy on both sides of a timing comparison. The postal worker
experiments deliberately exercise shared buffers as a control.

The release records in `eval/release_governance/` pin the exact contents of
`eval/person_names/run.exs` and `eval/shared_scanning/run.exs`. Use a separate
runner to experiment with different decoding options for these workloads.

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

### Strict and compatibility scores

Use `metrics.strict` to evaluate exact detection. A prediction matches one
supported annotation only when the entity type, start byte and exclusive end
byte all agree. A duplicate prediction counts as an extra prediction.
An unsupported annotation is excluded from recall, but every prediction
counts toward precision, including predictions outside the requested scope.

Let `T` be the number of exact matches, `P` the number of predictions and
`G` the number of supported annotations. The scorer pools these counts
across samples before computing each overall, per-entity or per-template
score. It never matches spans across samples.

| Field under `strict` | Calculation |
| --- | --- |
| `true_positives` | `T` |
| `false_positives` | `P - T` |
| `false_negatives` | `G - T` |
| `precision` | `T / P` |
| `recall` | `T / G` |
| `f1` | `2T / (P + G)` |
| `f2` | `5T / (P + 4G)` |

A zero denominator gives `nil` in Elixir, `null` in JSON and `n/a` in
Markdown. When only one side is empty, strict F1 and F2 are both zero.
When both sides are empty, all four ratios are undefined.

For example, suppose a detector finds an email exactly and only the first
name of an annotated full name. With two predictions and two annotations,
strict precision, recall, F1 and F2 are all 0.5. The compatibility scorer
records one offset mismatch separately, so its overall F1 is 1.0.
Wrong labels also have a separate diagnostic bucket in the overall score.

Existing JSON fields such as `metrics.f1` keep their compatibility meaning.
New reports include `metrics.strict.f1` alongside them. Look under
`per_entity.<entity>.strict` and `metrics.per_template.<id>.strict` for
breakdowns. Sweep rows include strict scores, while ranking and deltas
continue to use compatibility scores. Historical reports may lack `strict`.
IoU and normalized spans are separate diagnostics.

The historical comparison scripts in `eval/generalization/` and
`eval/release_candidate/` load the current scoring code into an older
checkout. Both use `eval/load_comparison.exs` to compile the helpers under
`metrics/`, the current scorer and its consumers together. This keeps the
report modules from resolving calls against the historical scorer.

### Redaction coverage and over-redaction

Run a local benchmark and open the JSON and Markdown pair in `eval/reports/`.

```sh
mix obscura.eval --compatibility --dataset generated_small --profile fast --full
```

The Markdown **Redaction Coverage** section summarizes `metrics.redaction_coverage`.
After timing detection, the runner passes the complete analyzer results to
`Obscura.anonymize/3` with default replacements. This preserves additional
ranges from overlapping detections and runs the model only once. Coverage
uses the resulting items' source byte offsets. The report stores counts
and ratios without the items, original values or replacement text.

All annotations in the selected documents count, even for an entity outside
the requested detection scope. A wrong label can still result in full
replacement. Each span counts independently, while byte totals use the
union of UTF-8 byte ranges within each document. The scorer pools counts
across documents before dividing. An undefined rate is `null` in JSON and
`n/a` in Markdown.

| Field inside `redaction_coverage` | Interpretation |
| --- | --- |
| `total`, `per_entity` | Counts of all, fully covered, partially covered and completely exposed annotations, overall and by annotated entity |
| `fully_covered_rate` | Fully covered spans divided by all annotated spans |
| `document_gap_rate` | Documents with at least one partial or exposed span divided by all documents |
| `annotated_byte_coverage` | `covered_bytes / annotated_bytes`. The remainder is `uncovered_bytes` |
| `over_redaction_rate` | `replaced_bytes_outside_annotations / replaced_bytes` |

For example, replacing 10 source bytes, including all 8 annotated bytes,
gives 100% annotated byte coverage and 20% over-redaction. Unannotated
bytes can still contain sensitive information. Both rates depend on the
quality of the annotations. The measurements apply to full placeholder
replacement only. They cannot establish protection under a custom operator.

JSON includes the same breakdown under `metrics.per_template.<id>.redaction_coverage`
and coverage for each sweep candidate. Selection still uses compatibility
scores. The analyzer and accuracy fixture suites also measure coverage.
Skipped, empty, prediction-only, mixed fixture and gold-derived NLP runs
omit coverage. A replacement failure stops the run before publishing partial
counts. Historical reports remain valid without this field.

The [standalone coverage benchmark](../eval/redaction_coverage/README.md)
runs `Obscura.redact/2` with prepared profiles on a frozen selection.
Compare results only when the sample IDs, detection options and profiles agree.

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
