# CI and Model Validation

Obscura separates dependency-light correctness from optional model and
accelerator validation.

## Supported Runtime Matrix

Obscura supports Elixir 1.18 and later. Pull-request CI validates every accepted
Elixir minor with one representative Erlang/OTP generation:

| Lane | Elixir | Erlang/OTP | Purpose |
| --- | --- | --- | --- |
| Minimum | 1.18.4 | 27.3.4.15 | Compatibility gate and unpacked Hex-package validation |
| Intermediate | 1.19.5 | 28.5 | Compatibility gate |
| Current | 1.20.5 | 29.2.1 | Complete dependency-light quality and evidence gates |

When changing `.tool-versions`, update the current row above and the runtime
pins in `ci.yml`, `optional-compatibility.yml`, `pages.yml`, and
`model-validation.yml` together. Run `mix test test/obscura/ci_toolchain_test.exs`
to check them against the development toolchain.

Elixir 1.18 is the first release with the built-in `JSON` module. The
minimum lane pairs it with OTP 27, Elixir 1.19 runs on OTP 28, and the
current Elixir 1.20 lane uses OTP 29. Scheduled optional-dependency
compatibility runs on all three pairs. Pages and controlled accelerator
workflows remain on the current pair; those jobs validate publication or
provisioned infrastructure rather than package compatibility.

Dependency and build caches are isolated by operating system, Elixir, OTP,
and lockfile. After a cache restore, CI removes Obscura's compiled application
files while retaining compiled dependencies. Compilation and tests then run in
separate Mix processes so compile-time changes to process-global state cannot
affect the test environment. A cold cache and a warm cache must produce the
same result.

Compatibility lanes set `OBSCURA_COMPATIBILITY_RUNTIME=1` to omit current-only
lint, type-analysis, and Syntect documentation tooling from the project
dependency graph. The compatibility graph retains all runtime dependencies,
ordinary test dependencies, Phoenix integration tests, and optional
Nx/Bumblebee contracts. The omitted tools are not dependencies of downstream
Obscura applications.

## Tier 1: Pull Requests

On every pull request and push to `main`, the current-runtime lane runs
`mix hex.audit` before resolving conditional dependencies. The build fails
if Hex reports a retired package or a security advisory for a locked version.
This lane also checks
formatting, warnings, unit/fixture behavior, authoritative manifest integrity,
static analysis, and documentation. Each compatibility lane compiles with
warnings as errors, runs the ordinary test suite, and verifies documentation
links. The minimum lane also compiles and smoke-tests the unpacked Hex package.

The current lane also runs the standard-library Python tests and
[release review verifier](release-governance.md#verification). CI checks
that prior findings remain accounted for. The separate `--gate --package PATH`
command verifies the tested archive and blocks release if a mandatory check
fails. Advisories require no sign-off.

The unused dependency check resolves all conditional dependencies with
`--check-locked` so enabling the accelerators cannot silently change the
audited Nx version. This workflow skips model downloads
and does not compile or run EXLA, Emily, EMLX, or Ortex.

Local equivalent:

```sh
mix ci.base
```

Run the compatibility subset under any supported Elixir/OTP pair with:

```sh
mix ci.compatibility
```

### Hex package check

The minimum runtime lane installs the unpacked Hex package in two isolated
consumers. One checks core functionality and missing-dependency errors
without Plug. The other checks request redaction and logger startup with Plug.
Both check that evaluation code, fixtures and contributor Mix tasks are
absent, load the packaged commands, then exercise analysis and redaction.
To repeat the check from the repository root, run the following commands.

```sh
root="$PWD"
work=$(mktemp -d)
mix hex.build --unpack --output "$work/package"
(cd "$work" && MIX_ENV=prod elixir "$root/scripts/verify_hex_package.exs" "$work/package")
(cd "$work" && MIX_ENV=prod elixir "$root/scripts/verify_hex_package.exs" "$work/package" --with-plug)
```

## Tier 2: Optional Compatibility

Scheduled/manual compatibility checks exercise optional parser and adapter
setup paths without large model downloads.

```sh
mix ci.optional
```

## Tier 3: Real Models and Accelerators

Real model jobs are manual or scheduled on controlled runners with
pre-provisioned assets. Apple GPU claims require a self-hosted Apple Silicon
runner and `OBSCURA_EMILY_FALLBACK=raise`.

Controlled jobs prepare with `offline: true` and `allow_download: false`.
Provisioning model caches is a separate operator-approved action; ordinary CI,
tests, analysis, and benchmark request loops never download assets. Preparation
unit tests use fake builders and temporary caches only.

```sh
mix ci.real_model_smoke
```

The alias evaluates `:balanced`, `:accurate` and `:openmed_pii` in separate
Mix processes. The controlled Apple and EXLA jobs also run the ExUnit NER
integration test. It checks the cached BERT model through detection, exact
redaction, structured data and reversible vault and LLM calls. An evaluation
report alone would miss failures in those calls.

### Running model tests

From a source checkout, use `mix test` for portable tests. The default
exclusions are `:spacy_model`, `:real_model` and `:experimental`.
`OBSCURA_SPACY_MODEL_DIR` still opts a nonempty path into ordinary spaCy
test runs. Dependency flags such as `OBSCURA_REAL_MODEL=1` and
`OBSCURA_GLINER_ORTEX=1` no longer select tests. Use an explicit command
even when model directories are already exported.

```sh
mix test.integration --profile efficient
OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise mix test.integration --profile ner
OBSCURA_REAL_MODEL_BACKEND=emlx mix test.integration --profile ner
OBSCURA_REAL_MODEL=1 OBSCURA_REAL_MODEL_BACKEND=exla mix test.integration --profile ner
```

- **Efficient** uses the [installed CPU runtime](efficient.md) or
  `OBSCURA_SPACY_MODEL_DIR` and `OBSCURA_SPACY_BINARY`. The Linux workflow
  selects every `:spacy_model` test across the checkout, including custom
  recognizers, phone fallback and identifier coverage. It also runs
  `MIX_ENV=test mix run --no-compile eval/release_governance/reader_gate.exs`
  against the same runtime. The [package gate](release-governance.md#verification)
  repeats the operator checks against the pinned archive.
- **NER** selects the `dslim/bert-base-NER` test suite. Cache that model
  and its `google-bert/bert-base-cased` tokenizer beforehand. The offline
  test defaults to EXLA (`OBSCURA_REAL_MODEL=1`) and also supports Emily and experimental EMLX.
  The uncompiled Nx evaluator can exceed the five-minute test timeout.
  The existing `:real_model` tag now selects only this suite.
- **Both** run with `mix test.integration` when the local assets and the
  chosen NER backend are available. Run `mix deps.get` with the same
  dependency flags first. No command provisions model weights.

Use `mix test.experimental --suite NAME` to select one row below. For
example, these tensor checks need Ortex but no model checkpoint.

```sh
OBSCURA_GLINER_ORTEX=1 mix deps.get
OBSCURA_GLINER_ORTEX=1 mix test.experimental --suite gliner_ortex
```

| Suite | Required local assets and runtime |
| --- | --- |
| `privacy_filter` | Native `OBSCURA_PRIVACY_FILTER_CHECKPOINT`. Choose `OBSCURA_PRIVACY_FILTER_BACKEND` from `exla` (default), `emily`, experimental `emlx` or `binary`. |
| `privacy_filter_parity` | Python-original layout in `OBSCURA_PRIVACY_FILTER_CHECKPOINT` or `.cache/privacy-filter/openai-original`. Use `emily` (default) or `binary`. |
| `gliner_ortex` | `OBSCURA_GLINER_ORTEX=1` for tensor checks. |
| `gliner_knowledgator` | Ortex and `OBSCURA_GLINER_MODEL_DIR` for the base model. |
| `gliner_urchade` | Ortex and `OBSCURA_GLINER_URCHADE_MODEL_DIR` for CPU inference and Python parity. |
| `gliner_coreml` | The Urchade export and an Ortex build with CoreML on macOS. |
| `gliner_nvidia` | Ortex and `OBSCURA_GLINER_NVIDIA_MODEL_DIR` for the NVIDIA ONNX export. |
| `gliner_native` | Emily GPU (`OBSCURA_GLINER_NATIVE=1`) or experimental EMLX GPU (`OBSCURA_GLINER_NATIVE_BACKEND=emlx`), `OBSCURA_GLINER_NATIVE_MODEL_DIR` and `full_oracle.safetensors` under `OBSCURA_GLINER_NATIVE_ORACLE_DIR` (default `.cache/gliner-native-full-parity`). |
| `gliner_spikes` | Emily GPU and `oracles.safetensors` under `OBSCURA_GLINER_NATIVE_SPIKE_DIR` (default `.cache/gliner-native-spikes`). |

Keep `OBSCURA_GLINER_ORTEX=1` set for all Ortex rows. For the other
backends see [optional dependencies](optional-dependencies-and-assets.md).
Unknown selectors and missing prerequisites fail the requested run.
A successful tensor test provides no evidence of model accuracy.

### Controlled model jobs

The Ortex job requires the Knowledgator export. Repository variables for
the Urchade and NVIDIA directories enable their respective checks.
`OBSCURA_ENABLE_COREML_CI=true` adds the separate CoreML check.
Apple runners can opt into Python parity with
`OBSCURA_PRIVACY_FILTER_PARITY_CHECKPOINT` and the two native GLiNER suites
with their model or spike directory variables. Unconfigured steps provide
no evidence for those suites.

When `OBSCURA_ENABLE_OPERATIONAL_BENCHMARK_CI` is `true`, the controlled Apple
or Linux job also runs the full operational matrix with pre-provisioned
datasets and assets. It generates evidence but does not auto-promote it.
Promotion remains a reviewed clean-source action.

Long-duration soak execution is independently gated. Apple/Emily uses
`OBSCURA_ENABLE_APPLE_SOAK_CI=true`; Linux/EXLA uses
`OBSCURA_ENABLE_EXLA_SOAK_CI=true`. Each controlled job runs the canonical
60-minute matrix and uploads only privacy-safe working reports for review.
Committed authoritative soak hashes are verified by dependency-light CI.
The separate sustained-latency diagnostic manifest is also verified by
dependency-light CI. Diagnostic execution remains a controlled/manual
Apple/Emily operation because canonical confirmation requires paired controls,
ten- and thirty-minute model runs, and reviewed causal interpretation.

## Privacy release check

`mix ci.base` runs the [differential redaction check](../eval/privacy_differential/README.md)
after the test suite. Run `mix run eval/privacy_differential/run.exs`
independently to compare 24,576 cases with the pinned main reference,
exercise entity filters and verify person, street and location callback isolation.
The default run works offline without model assets.

## Security

- Workflows use minimum token permissions.
- Model data and credentials are not uploaded as artifacts.
- Raw benchmark datasets are not uploaded.
- Model jobs use concurrency controls and timeouts.
- Hosted runners do not claim Metal GPU validation.

`mix ci.base` also runs
`mix obscura.docs.verify`, which rejects broken or
machine-specific local Markdown links while ignoring fenced examples and
external URLs.

The workflows under `.github/workflows/` are the executable source of truth;
this document describes their intended boundaries and local reproduction.

## Workflow Map

| Workflow | Trigger | Runner | Local command |
| --- | --- | --- | --- |
| `ci.yml` | pull requests and pushes to `main` | GitHub-hosted Ubuntu, Elixir 1.18 through 1.20 with representative OTP generations | `mix ci.compatibility` and `mix ci.base` |
| `optional-compatibility.yml` | weekly and manual | GitHub-hosted Ubuntu, all supported Elixir minors | `mix ci.optional` |
| `model-validation.yml` Apple | weekly/manual when enabled | `[self-hosted, macOS, ARM64, obscura-metal]` | `mix ci.real_model_smoke` with Emily environment |
| `model-validation.yml` EXLA | weekly/manual when enabled | `[self-hosted, Linux, X64, obscura-exla]` | `mix ci.real_model_smoke` with EXLA environment |
| `model-validation.yml` GLiNER | weekly/manual when enabled | `[self-hosted, macOS, ARM64, obscura-ortex]` | `mix test.experimental --suite gliner_ortex` and configured models |
| `model-validation.yml` operational | weekly/manual when enabled | controlled Apple/Emily or Linux/EXLA runner | `mix obscura.operational.benchmark` |
| `model-validation.yml` soak | weekly/manual when enabled | controlled Apple/Emily or Linux/EXLA runner | four canonical `mix obscura.operational.soak` runs |

Controlled jobs are disabled unless their repository variables are exactly
`true`: `OBSCURA_ENABLE_APPLE_MODEL_CI`, `OBSCURA_ENABLE_EXLA_MODEL_CI`,
and `OBSCURA_ENABLE_ORTEX_MODEL_CI`. A skipped job
means infrastructure was not enabled; it is not passing model evidence.
Full operational execution additionally requires
`OBSCURA_ENABLE_OPERATIONAL_BENCHMARK_CI=true`.
Soak execution instead requires `OBSCURA_ENABLE_APPLE_SOAK_CI=true` or
`OBSCURA_ENABLE_EXLA_SOAK_CI=true`.

The Apple and Linux jobs require `OBSCURA_PRIVACY_FILTER_CHECKPOINT` as a
runner-local repository variable. Model repository authentication, when
required, uses the protected `HF_TOKEN` secret.

No workflow uploads model caches, raw datasets, reports containing source text,
or credentials. Consequently there is no model artifact retention window to
manage; GitHub's dependency cache contains only build/dependency material on
the dependency-light jobs.
