# End-to-end redaction coverage

This benchmark asks how much annotated PII each stable profile removes from
the original text when an application calls `Obscura.redact/2`. The
[aggregate results](results.json) record one run per profile and dataset on
the production code at `6ffa073`, with the evaluation code in this directory
and [RedactionCoverage](../../tooling/obscura/eval/redaction_coverage.ex).
These measurements supplement the [authoritative detection
benchmarks](../authoritative/README.md). They use a different scoring policy
and have not been promoted into the release manifest.

## Results

The [hybrid rule and overlap comparison](hybrid-comparison.md) covers the
updated profiles and the precision tradeoff. The [performance comparison](performance.md)
measures end-to-end latency, throughput and memory against main. The tables
below describe the original baseline.

### Original baseline

Across 2,648 documents, `:efficient` fully covered the most annotations and
left the fewest completely exposed. Even with that profile, 1,444 documents
contained at least one partially covered or exposed annotation. The pooled
counts weight each span equally, so the 500 Nemotron documents contribute
4,086 of the 8,933 spans.

| Profile | Fully covered | Partially covered | Exposed | Documents with any gap | Replaced bytes outside annotations / all replaced bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| `:fast` | 3,141 (35.2%) | 181 | 5,611 | 1,783 | 591 / 48,605 (1.2%) |
| `:efficient` | 4,980 (55.7%) | 431 | 3,522 | 1,444 | 2,170 / 70,068 (3.1%) |
| `:balanced` | 3,844 (43.0%) | 401 | 4,688 | 1,664 | 2,223 / 56,960 (3.9%) |
| `:accurate` | 3,887 (43.5%) | 414 | 4,632 | 1,661 | 2,223 / 57,342 (3.9%) |

The default scopes explain much of the difference. Of 1,456 street-address
annotations, `:efficient` fully covered 675 and partially covered 231.
`:accurate` fully covered 4 and partially covered 216. Its default scope
omits street addresses and dates. The reverse tradeoff appears for
organizations, where `:accurate` fully covered 370 of 622 and `:efficient`
covered 106. Address annotations may represent individual components.

### Shared eight entity types

Restricting the denominator to 4,320 annotations narrows the gap. On Synth V2
alone, `:accurate` fully covered 1,340 of the 1,575 shared spans, four more
than `:efficient`. Profile rankings depend on the dataset and the labels
the application needs to protect.

| Profile | Fully covered | Partially covered | Exposed |
| --- | ---: | ---: | ---: |
| `:fast` | 1,822 (42.2%) | 109 | 2,389 |
| `:efficient` | 3,547 (82.1%) | 111 | 662 |
| `:balanced` | 3,314 (76.7%) | 125 | 881 |
| `:accurate` | 3,357 (77.7%) | 126 | 837 |

### All annotations by dataset

| Dataset | Profile | Fully covered | Partially covered | Exposed |
| --- | --- | ---: | ---: | ---: |
| Generated holdout | `:fast` | 971 (48.9%) | 36 | 977 |
| Generated holdout | `:efficient` | 1,306 (65.8%) | 114 | 564 |
| Generated holdout | `:balanced` | 795 (40.1%) | 123 | 1,066 |
| Generated holdout | `:accurate` | 820 (41.3%) | 126 | 1,038 |
| Synth V2 | `:fast` | 1,184 (41.4%) | 39 | 1,640 |
| Synth V2 | `:efficient` | 1,829 (63.9%) | 166 | 868 |
| Synth V2 | `:balanced` | 1,573 (54.9%) | 164 | 1,126 |
| Synth V2 | `:accurate` | 1,588 (55.5%) | 174 | 1,101 |
| Nemotron test subset | `:fast` | 986 (24.1%) | 106 | 2,994 |
| Nemotron test subset | `:efficient` | 1,845 (45.2%) | 151 | 2,090 |
| Nemotron test subset | `:balanced` | 1,476 (36.1%) | 114 | 2,496 |
| Nemotron test subset | `:accurate` | 1,479 (36.2%) | 114 | 2,493 |

## Method

The runner loads the [frozen selections](../authoritative/selections) through
`Obscura.Eval.Operational.Dataset`, checking the dataset hash, sample count,
and ordered IDs. Each profile processes the same 648 held-out generated
documents, 1,500 Synth V2 documents and 500 Nemotron test documents. We
prepare each runtime once, use its default entity scope, thresholds, overlap
resolution and placeholder replacements, and disable text inclusion in
detections. A missing dataset, failed preparation or failed redaction aborts
the run. The runner writes the report only after all requested runs succeed.

For each document, merge the source byte intervals of the final replacement
items. Offsets are half-open UTF-8 byte ranges in the original input. Changes
in output length do not affect later spans. Each gold annotation contributes
once to exactly one bucket, regardless of the predicted label.

- **Fully covered** means every byte was replaced, possibly by several items.
- **Partially covered** means at least one byte was replaced and at least one
  survived, including any gap between replacements.
- **Exposed** means none of the bytes were replaced.

A document with any partial or exposed span counts once under
`documents_with_uncovered_pii`. Overlapping gold annotations count separately
as spans. For the byte totals we merge annotations too, so each original byte
counts at most once. `replaced_bytes_outside_annotations` measures the extra
text removed. Missing labels can make legitimate redactions look excessive.

The main denominator includes every annotation in the selected documents,
even unsupported or unmapped labels. The per-entity breakdown uses the
[shared label mapping](../../tooling/obscura/eval/entity_mapping.ex), with unmapped
labels grouped under `unknown`. The `common_entities` subtotal restricts scoring
to credit cards, email, IP addresses, locations, people, phones, URLs and US
SSNs. This is a filter on the gold labels after redaction. Other recognizers
can still cover those spans.

These are synthetic data with differing label distributions. Coverage
measures removal at annotated positions. It cannot establish that all PII
was labeled, that a person cannot be reidentified, or that a partial span
is harmless. Only full placeholder replacement is scored. Masking with
retained characters and arbitrary custom operators require different scoring.

## Reproduce

Pass `--with-precision` to also call `Obscura.analyze/2` with the eight
shared labels explicitly requested. This adds a second pass over the same
documents. The `common_precision` field reports exact type and byte matches
divided by **all predictions** as `strict_precision`. The repository's
`compatibility_precision` divides those matches by matches plus false
positives, accounting for wrong labels and offset mismatches separately.
An empty denominator yields `null`. Pool counts before dividing across
datasets. Coverage continues to use the default redaction scope.

From the repository root, a dependency-light run on the two committed
snapshots needs no models or network access.

```sh
mix run eval/redaction_coverage/run.exs \
  --profile fast \
  --dataset generated_large_template_heldout \
  --dataset synth_dataset_v2_all
```

Repeat `--profile` or `--dataset` to select more than one. Omitting a flag
selects all stable profiles or all three datasets respectively. The default
output is `eval/reports/redaction-coverage.json`. The report excludes input
text, output text, replacement values, individual offsets and sample IDs.

For the full run, provision the [efficient assets](../../docs/efficient.md)
and the pinned [balanced and accurate models](../../docs/profiles.md) in
advance. The runner prepares from local caches only. It also needs the
converted Nemotron subset. Use the test parquet from `nvidia/Nemotron-PII`
revision `b70ffaf5ff39e079776134c5bf4381f00a9fd1ed`, SHA-256
`1a4b0512ecb5370f0992d29d0f9c07351e6de13f0d7ea33bb18cecb984780247`.
The converter records the relative input path in the JSON, so use the path
below to reproduce the selection hash. It requires Python with PyArrow.

```sh
python3 eval/datasets/nemotron_pii_to_obscura_json.py \
  --input .cache/obscura-research/datasets/nvidia-Nemotron-PII/data/test-00000-of-00001.parquet \
  --output .cache/obscura-research/datasets/nvidia-Nemotron-PII/nemotron_pii_test_subset.json \
  --split test --limit 500
```

The recorded run used Apple Silicon, CPU for `:fast` and `:efficient`, and
Emily with fallback disabled for `:balanced` and `:accurate`.

```sh
MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise \
  mix run eval/redaction_coverage/run.exs --output eval/reports/redaction-coverage.json
```
