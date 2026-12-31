# Using the command line

Run detection, redaction and config generation inside a project that
depends on Obscura. Start with synthetic text. Real values on a command
line can end up in shell history.

Detection, redaction and prediction export use `:fast` unless you select
another profile with `--profile`. The default runs locally without a model.

In this checkout, Mix commands reject unknown flags and repeated single-value
flags. Supply a single input path to `obscura.detect` or `obscura.redact`.
Explicitly repeatable flags such as `--file` in checkpoint setup remain valid.

## Detect

```sh
printf 'Email jane@example.com' | mix obscura.detect --stdin --format json
```

The result identifies an email at byte offsets 6 to 22 and omits its value.
For a file, run `mix obscura.detect note.txt`. Use `--include-text` only
when it is safe to display original values.

## Redact

```sh
mix obscura.redact note.txt --out note.redacted.txt
mix obscura.redact note.txt --stdout
printf 'Email jane@example.com' | mix obscura.redact --stdin --stdout
```

The last command prints `Email [EMAIL]`. Writing to an existing file
requires `--force`. Redacted text may still contain sensitive values.

## Config

```sh
mix obscura.gen.config
mix obscura.gen.config --write config/runtime.exs
mix obscura.gen.config --write config/runtime.exs --force
```

Generated config recommends stable local profiles. Model-backed runtime assets
must still be prepared explicitly by the host application.

## Repository commands

For evaluation, fixtures, prediction export, Presidio comparisons, NER smoke
tests, OpenMed optimization and operational benchmarks, use an Obscura
source checkout matching the version you want to test. The Hex package
omits these commands and their datasets. Run them from the repository
root in the default `dev` environment or with `MIX_ENV=test`.

```sh
mix deps.get
mix obscura.fixtures
mix obscura.eval --compatibility --dataset generated_small --profile fast --limit 5
```

Open the report pair in `eval/reports/`. The **Redaction Coverage** section
shows how much annotated text default replacements removed and how many
replaced bytes fell outside annotations. See the
[measurement definitions](https://github.com/hfiguera/obscura/blob/main/docs/evaluation-tooling.md#redaction-coverage-and-over-redaction)
for the denominators and limits.

### Prediction Export

Run the export task against a local dataset.

```sh
mix obscura.export.predictions \
  --dataset synth_dataset_v2 \
  --profile fast \
  --limit 25 \
  --out eval/predictions/obscura_fast.jsonl
```

Each JSONL line uses Presidio-compatible character offsets and omits raw text and detected values.
