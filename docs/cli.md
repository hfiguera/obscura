# Using the command line

Run these Mix tasks inside a project that depends on Obscura. Start with
synthetic text. Real values on a command line can end up in shell history.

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

## Prediction Export

For benchmark development in the Obscura repository, run the export
task against a local dataset. The Hex package excludes the datasets.

```sh
mix obscura.export.predictions \
  --dataset synth_dataset_v2 \
  --profile fast \
  --limit 25 \
  --out eval/predictions/obscura_fast.jsonl
```

Each JSONL line uses Presidio-compatible character offsets and omits raw text and detected values.
