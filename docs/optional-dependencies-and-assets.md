# Optional dependencies and assets

Use this reference to configure a phone parser, select a model backend
or manage cached files. For the first run, follow the setup guide for
[Efficient](efficient.md) or [Balanced and Accurate](hybrid-setup.md).
The default `:fast` profile needs no additional installation.

The dependency examples below describe **Obscura 0.5.4**. For Hex 0.2.0,
use the [release dependency versions](hybrid-setup.md#choose-dependencies).
Add only the libraries you use to your existing `deps/0`.

- [Validate phone numbers](#parser-backed-phone-validation)
- [Select a backend](#bumblebee-and-nx)
- [Prepare and cache models](#explicit-runtime-preparation)
- [Check model revisions](#model-assets)
- [Troubleshoot setup](runtime-diagnostics.md)

## Parser-Backed Phone Validation

The optional `ex_phone_number` integration improves international telephone
validation and remains caller-controlled because region policy affects which
digit strings are valid.

```elixir
{:ex_phone_number, "~> 0.4.12"}
```

For Fast and Efficient, set `phone_parser: :hybrid` to keep the deterministic
rules and validate additional candidates. Choose `:phone_regions` for your
national numbers. See [hybrid mode](recognizers.md#hybrid-mode) for the
limits of this setting.

To use the parser for the standard candidates as well, select the adapter
and regions explicitly.

```elixir
Obscura.analyze("Call +1 202-555-0188",
  profile: :fast,
  phone_parser: Obscura.Recognizer.Phone.ExPhoneNumberValidator,
  phone_regions: ["US", "GB"]
)
```

Obscura rejects obvious date-shaped and repeated-digit junk before accepting
parser-backed phone candidates, but applications must still benchmark their
region mix.

## Bumblebee and Nx

The `:balanced` and `:accurate` profiles use token classification through
Bumblebee/Nx.

When moving from Nx 0.x, update the model dependencies together. The tested
stack uses Nx 1.1, Bumblebee 0.8, Axon 0.9 and Safetensors 0.2. Remove any
overrides that pin an older Nx. Applications using only the deterministic
profiles need no model dependencies.

Host applications should include:

```elixir
[
  {:nx, "~> 1.1"},
  {:bumblebee, "~> 0.8.0"}
]
```

Then choose a backend. BinaryBackend is useful for correctness smoke tests but
is not the recommended performance path for large NER models.

### Emily on macOS Apple Silicon

Emily 1.4 requires Elixir 1.18 or later. It is the current development
backend used for Metal/GPU model benchmarks.

```elixir
{:emily, "~> 1.4"}
```

In an application, run `mix deps.get`. For development in the Obscura checkout, use the conditional dependency instead.

```sh
OBSCURA_REAL_MODEL_BACKEND=emily mix deps.get
```

When running the Obscura model tests with provisioned assets, forbid silent fallback.

```sh
OBSCURA_REAL_MODEL_BACKEND=emily \
OBSCURA_EMILY_DEVICE=gpu \
OBSCURA_EMILY_FALLBACK=raise \
mix test.integration --profile ner
```

The presence of Emily does not by itself prove GPU use. Runtime and benchmark
metadata must identify the requested backend, actual backend, selected device,
and fallback policy. If device proof is unavailable, report it as unknown.

Emily is currently validated primarily for macOS Apple Silicon development and
benchmarking. It is not yet Obscura's universal production backend promise.

### Experimental EMLX on Apple Silicon

Applications can add `{:emlx, "~> 0.6.0"}` alongside Nx and the profile's
model dependencies. Use Bumblebee for `:balanced` and `:accurate`, or
Safetensors for `:openmed_pii`. EMLX compiles native code and downloads libmlx
during setup. The default EMLX 0.6.0 archive requires macOS 26.2 or newer.
The upstream compatibility build for older systems is untested here.

In this checkout, select the conditional dependency for each Mix invocation.

```sh
OBSCURA_REAL_MODEL_BACKEND=emlx mix deps.get
OBSCURA_REAL_MODEL_BACKEND=emlx mix obscura.profile.check --profile balanced --backend emlx --prepare --offline
```

With [the model cached](hybrid-setup.md), prepare a reusable runtime.

```elixir
{:ok, runtime} = Obscura.Profile.prepare(:balanced, real_model_backend: :emlx, offline: true)
Obscura.analyze("Alice lives in Paris.", profile: runtime)
```

This path sets both the Nx tensor backend and EMLX compiler to `:gpu`.
Emily fallback and device options do not apply. Use one backend per VM.
Preparation changes Nx global defaults. For NER, keep the default fixed sequence
length to limit compilation and cache growth. EMLX 0.6.0 leaves its compile
cache unbounded by default. Applications that vary input shapes can configure
`EMLX.CompileCache` limits.

For native Privacy Filter, prepare `:openmed_pii` with `backend: :emlx` and
`checkpoint: path`. The OpenMed decoder, sequence buckets and scoring policy
stay unchanged. The Python-original checkpoint layout is unsupported on EMLX.
With a local OpenMed checkpoint, run the following in this checkout.

```sh
export OBSCURA_PRIVACY_FILTER_BACKEND=emlx
export OBSCURA_PRIVACY_FILTER_CHECKPOINT=.cache/privacy-filter/openmed-nemotron-v2
mix deps.get
mix obscura.profile.check --profile openmed_pii --backend emlx --prepare --offline
mix test.experimental --suite privacy_filter
```

Large OpenMed windows can use tens of GiB of live MLX buffers. Start with one
caller and measure memory on representative inputs before adding concurrency.
See the [OpenMed comparison](../eval/mlx/README.md#native-privacy-filter)
for the workload and allocator settings.

For concurrent NER callers, try adding `emlx_queues: 2` to the preparation
options above. Both `obscura.profile.check` and `obscura.profile.prepare`
accept `--emlx-queues 2`. Omitting this option uses the current EMLX queue,
normally the default GPU queue. The experimental option accepts one to four
dedicated queues per prepared runtime. Each owns a native thread and GPU
stream. Reuse the runtime across callers. The two models in `:accurate` share
the queues. Each NER prediction runs on the next queue in rotation and restores
the process's previous queue afterwards. This does not start caller processes
or limit how many requests can run concurrently.

More queues can raise peak memory through overlapping inference. Check the
actual workload before increasing the count. The host can set an allocator
cache target in bytes with `EMLX.set_cache_limit/1`. This affects all MLX
users in the VM. Obscura leaves it unchanged. It controls reusable buffers,
independently of the compile cache, and does not cap live tensor memory.

### EXLA

EXLA is conditional in the Obscura development project:

```sh
OBSCURA_REAL_MODEL=1 mix deps.get
```

Downstream applications can add:

```elixir
{:exla, "~> 1.1"}
```

EXLA does not imply GPU. Record whether the actual client is CPU, CUDA, or
another supported target.

### Explicit Runtime Preparation

Preparing a profile is an explicit operation which may populate the configured
Hugging Face cache:

```elixir
{:ok, runtime} =
  Obscura.Profile.prepare(:balanced,
    allow_download: true,
    real_model_backend: :emily,
    compile: [batch_size: 1, sequence_length: 128]
  )

Obscura.analyze("Rachel works at Google in Paris.", profile: runtime)
```

The runtime owns reusable serving resources. Build it during controlled
application initialization, supervision setup, or a dedicated warmup phase. Do
not build it inside every request.

`allow_download` defaults to `false`. Without it, remote repositories are
opened with Bumblebee offline mode and only complete cached assets may be used.
`offline: true` always forbids network access, even if download authorization
was also passed. `allow_download` authorizes network I/O only; it does not
accept third-party terms or establish commercial-use authorization. Review the
reported asset licensing metadata as a separate deployment decision.

Use the preparation task to populate a cache with structured progress:

```sh
mix obscura.profile.prepare \
  --profile balanced \
  --backend emily \
  --allow-download \
  --timeout 1800000 \
  --inactivity-timeout 300000
```

For model-backed profiles, preparation emits an `asset_license_notice` before
the preparation-started event whenever Obscura knows that a model has a
specific commercial-use requirement. Human-readable task output prints the
notice directly; `--json` includes the same fields as structured progress.

The effective cache directory follows explicit repository `cache_dir`, then
`BUMBLEBEE_CACHE_DIR`, then the operating-system Bumblebee cache location.
The local Mix task prints that path; public diagnostics and telemetry expose
only the source and status so home directories do not leak. `--json` is
newline-delimited JSON and suppresses Bumblebee's terminal progress bar.

The controlled preparation worker has an overall timeout and an inactivity
timeout. Cache-byte growth and stage transitions reset inactivity. On timeout,
abnormal exit, or interrupted transfer, unreferenced files lacking Bumblebee
metadata are moved under `.obscura-quarantine` in the selected cache. A later
authorized preparation retries cleanly. Complete metadata-backed entries are
never quarantined.

The repository task `obscura.operational.benchmark` loads models and tokenizers offline,
counts lifecycle construction stages, and fails promotion if the canonical
request path reconstructs the runtime. Promoted operational conclusions are
summarized in [benchmark results](benchmark-status.md).

The accurate profile prepares both models:

```elixir
{:ok, runtime} =
  Obscura.Profile.prepare(:accurate,
    allow_download: true,
    real_model_backend: :emily
  )
```

It routes requests by requested entity. For location requests TNER always runs;
Jean-Baptiste runs only when TNER has no accepted location. A request that
excludes `:location` does not invoke the specialist, but the runtime prepares
both resources up front to keep request handling network-free and reusable.

## Model Assets

### TNER OntoNotes5

- Alias: `tner_roberta_large_ontonotes5`
- Model: `tner/roberta-large-ontonotes5`
- Tokenizer: `tner/roberta-large-ontonotes5`
- Pinned revision: `0bce50f7884d5bb040469c907c897d4b061ccbb4`
- Published weight size: approximately 1.42 GB, excluding cache metadata and
  backend/runtime memory
- Used by: stable `:balanced` and `:accurate`
- Adapter: Bumblebee token classification
- Commercial use: requires an LDC for-profit membership, as directly confirmed
  by LDC on 2026-07-22

The profile integration is stable, but Obscura does not bundle, distribute,
sublicense, or license the checkpoint and cannot verify LDC membership.
Noncommercial use remains subject to the applicable LDC and upstream terms.
LDC did not conclusively answer whether the checkpoint publisher was authorized
to redistribute the trained weights. See [model terms](model-asset-licensing.md).

### Urchade GLiNER Multi PII

- Alias: `urchade_gliner_multi_pii_v1`
- Model: `urchade/gliner_multi_pii-v1`
- Pinned revision: `1fcf13e85f4eef5394e1fcd406cf2ca9ea82351d`
- Used by: public experimental profile `:hybrid_gliner_urchade`
- Adapter: `Obscura.Recognizer.GLiNER.Ortex`
- Dependency: conditional optional Obscura fork of `ortex 0.1.10`
- Assets: locally exported `model.onnx`, tokenizer/config files from
  `microsoft/mdeberta-v3-base`
- Reported license: Apache-2.0; full provenance still requires project-owner
  review

Host applications selecting this profile must add the CPU runtime and tokenizer
dependencies explicitly. The Hex release of Ortex 0.1.10 requires Nx 0.x.
Copy the source from `vendor/ortex` in the matching Obscura repository
revision into the host project at the path below. The Obscura Hex package
excludes this fork.

```elixir
[
  {:ortex, path: "vendor/ortex"},
  {:tokenizers, "~> 0.5.1"}
]
```

The upstream checkpoint does not publish a directly usable ONNX bundle.
Generate it with the pinned script and lock in `eval/gliner/`; do not place
weights in the application package or repository. The native adapter passes
its parity checks but failed the three `:balanced` promotion gates. It is
publicly available only as an experimental CPU-only general NER option, not as
an accuracy replacement for `:balanced`. Current comparative metrics are in
[benchmark results](benchmark-status.md).

Prepare and reuse the runtime:

```elixir
{:ok, runtime} =
  Obscura.Profile.prepare(:hybrid_gliner_urchade,
    model_dir: ".cache/gliner/urchade-gliner-multi-pii-v1"
  )

Obscura.analyze("Rachel works at Google in Paris.", profile: runtime)
```

The project-local Ortex fork adds structured CoreML options and ONNX Runtime
profiling. On Apple Silicon, callers can explicitly request:

```elixir
Obscura.Recognizer.GLiNER.Ortex.build(
  model: :urchade_gliner_multi_pii_v1,
  model_dir: model_dir,
  execution_providers: [:coreml],
  coreml_options: [
    model_format: :ml_program,
    compute_units: :cpu_and_gpu,
    require_static_input_shapes: false,
    enable_on_subgraphs: false
  ],
  profile_prefix: ".cache/ortex-profiles/urchade"
)
```

This is a diagnostic path, not a recommended accelerator configuration. The
current dynamic export preserves output parity but is substantially slower than
CPU and uses extensive CPU fallback. `finish_profiling/1` proves provider
assignment, not GPU-only execution. Model assets and generated native binaries
remain outside the package and repository.

Urchade also has an experimental native Nx adapter for Apple Silicon.
Emily remains its default. Select EMLX with `backend: :emlx` at build time.

```elixir
{:ok, serving} =
  Obscura.Recognizer.GLiNER.Native.build(
    model_dir: ".cache/gliner-urchade-native",
    backend: :emlx,
    label_profile: :open_class
  )

Obscura.Recognizer.GLiNER.analyze("Alice lives in Paris.", serving: serving)
```

The native adapter requires Nx, Safetensors, Tokenizers and either Emily
or EMLX. It reads a [local native export](../eval/gliner/README.md#native-urchade)
with `model.safetensors`, `tokenizer.json`, `gliner_config.json` and
`obscura_native_manifest.json`. The compiler and tensor transfers target
the GPU explicitly. Obscura checks the result backend and leaves global
Nx defaults alone. The public `:hybrid_gliner_urchade` profile continues
to use Ortex CPU. Native GLiNER has no public profile.

The registry and asset manifest pin the reviewed revision. Authoritative
benchmarks must continue recording it so an upstream branch change cannot
silently alter profile behavior.

### Jean-Baptiste Location Specialist

- Alias: `jean_baptiste_roberta_large_ner_english`
- Model: `Jean-Baptiste/roberta-large-ner-english`
- Tokenizer fallback: `FacebookAI/roberta-large`
- Model revision: `8f3abc1ef81ffbbb0e80568d4fed1dd10d459548`
- Tokenizer revision: `722cf37b1afa9454edce342e7895e588b6ff1d59`
- Published fine-tuned weight size: approximately 1.42 GB; `:accurate` also
  needs the TNER weights and both tokenizer repositories
- Used by: stable `:accurate`
- Adapter: Bumblebee token classification
- Fine-tuned model license: MIT; verify base/tokenizer terms

The tokenizer fallback is intentional because the fine-tuned repository does
not provide the Rust-compatible tokenizer artifact expected by the current
path. Authoritative runs must record both pinned repositories and revisions.

## Native Privacy Filter

The `:openmed_pii` profile uses Obscura's native Privacy Filter architecture.
It does not use Bumblebee's normal token-classification architecture loader.

Host dependencies:

```elixir
[
  {:nx, "~> 1.1"},
  {:safetensors, "~> 0.2.0"}
]
```

Prepare the checkpoint explicitly:

```sh
mix obscura.privacy_filter.setup \
  --repo OpenMed/privacy-filter-nemotron-v2 \
  --checkpoint .cache/privacy-filter/openmed-nemotron-v2
```

Validate before starting inference:

```sh
mix obscura.privacy_filter.checkpoint \
  --checkpoint .cache/privacy-filter/openmed-nemotron-v2
```

Prepare a reusable runtime:

```elixir
{:ok, runtime} =
  Obscura.Profile.prepare(:openmed_pii,
    checkpoint: ".cache/privacy-filter/openmed-nemotron-v2",
    backend: :emily
  )
```

At minimum, the native checkpoint requires `config.json` and one or more
Safetensors files. The inspected OpenMed v2 repository also publishes
`tokenizer.json`, `tokenizer_config.json`, and `label_space_fine_v1.json`.
Python-original layout additionally requires `dtypes.json` and
`viterbi_calibration.json` and must be selected explicitly.

Checkpoint paths and hashes belong in local configuration and authoritative
benchmark metadata, not in the Hex package. The model's inspected license
metadata is not a clear production grant; verify it before deployment.

## GLiNER, Native MLX, and Generic Ortex

GLiNER and generic token-classification Ortex adapters remain advanced,
experimental capabilities rather than stable product profiles.

Project development setup:

```sh
OBSCURA_GLINER_ORTEX=1 mix deps.get
OBSCURA_GLINER_NATIVE=1 mix deps.get
OBSCURA_GLINER_NATIVE_BACKEND=emlx mix deps.get
```

Dependencies:

```elixir
{:ortex, path: "vendor/ortex"}
{:tokenizers, "~> 0.5.1"}
```

GLiNER with Ortex requires a compatible ONNX graph, `tokenizer.json`, and GLiNER config.
Configure `OBSCURA_GLINER_MODEL_DIR` or explicit paths. Generic token
classification uses `OBSCURA_NER_ORTEX_MODEL_DIR` or explicit options.

The experimental `:nvidia_gliner_pii_v1` model alias uses a pinned local export
of `nvidia/gliner-PII`. It has no public product profile and is not included in
the authoritative matrix. The export is approximately 1.78 GB and requires
the exact ONNX, tokenizer, and config hashes recorded in
`eval/gliner/nvidia-export-reference.json`. Configure the asset directory with
`OBSCURA_GLINER_NVIDIA_MODEL_DIR` for tagged parity tests or pass `model_dir`
directly.

For the native adapter, set `OBSCURA_GLINER_NATIVE_MODEL_DIR` to the exported
bundle. In this checkout, use `OBSCURA_GLINER_NATIVE_BACKEND=emlx` on each Mix
invocation to include EMLX and Tokenizers and select EMLX by default. Use
`OBSCURA_GLINER_NATIVE=1` for Emily. An explicit native `backend:` option takes
precedence over the environment. Keep generated assets local.

For the independent adapter, checkpoint and GPU tests, see the
[model test commands](https://github.com/hfiguera/obscura/blob/main/docs/ci-and-model-validation.md#running-model-tests).

No ONNX model is bundled. ONNX Runtime execution provider availability is
platform-specific and must be recorded in benchmark metadata.

## Network Policy

| Operation | Network allowed by default? |
| --- | --- |
| `Obscura.analyze/2` with local profiles | No |
| `Obscura.redact/2` with local profiles | No |
| `Obscura.Profile.validate_runtime/2` | No |
| `Obscura.Profile.prepare/2` with Hugging Face sources | No, requires `allow_download: true` |
| Privacy Filter setup Mix task | Yes, explicit operation |

External-service calls are application-owned custom-recognizer behavior and are
not part of Obscura's built-in profiles or capability manifest.

Readiness checks must be offline. They inspect modules, paths, layouts, hashes,
and reusable serving presence without contacting model hubs or providers.

## Cache and Cleanup

Obscura does not own one global cache. The host controls:

- Hugging Face/Bumblebee cache location;
- `.cache/privacy-filter` checkpoint directories;
- GLiNER/Ortex model directories;
- Mix dependency/build caches;
- ignored Python virtual environments.

Never delete shared caches automatically from library code. Cleanup commands
are operator actions and should target only an explicitly configured directory
or dependency.

## Common Diagnostics

| Code | Meaning |
| --- | --- |
| `missing_optional_dependency` | Required optional Hex dependency is unavailable |
| `missing_model_asset` | Reusable serving or model files were not prepared |
| `missing_tokenizer_asset` | Required tokenizer is unavailable or mismatched |
| `missing_checkpoint` | Privacy Filter checkpoint path was not supplied/found |
| `checkpoint_incomplete` | Required checkpoint files are missing/truncated |
| `checkpoint_layout_mismatch` | Native versus Python-original contract is wrong |
| `checkpoint_hash_mismatch` | Local file differs from the pinned manifest |
| `unsupported_backend` | Backend name is not supported by the adapter |
| `backend_device_unavailable` | Requested CPU/GPU device could not be selected |
| `backend_fallback_forbidden` | Runtime attempted a forbidden fallback |
| `model_load_failed` | Model architecture/files could not be loaded |
| `tokenizer_load_failed` | Tokenizer files or architecture are incompatible |
| `serving_build_failed` | Runtime serving could not be constructed |

Use `Obscura.Diagnostic.format/1` for human output and inspect its stable `code`
for programmatic handling. Diagnostic inspection omits nested causes and local
paths by default.

## Production Checklist

Before deploying an optional capability:

1. Pin Obscura and optional dependency versions.
2. Pin immutable model and tokenizer revisions.
3. Record and verify local asset hashes.
4. Review every model and base-model license.
5. Run profile readiness offline.
6. Warm reusable serving resources before accepting traffic.
7. Prove actual backend/device and forbid silent fallback.
8. Benchmark the deployment hardware and representative data.
9. Define memory, concurrency, timeout, and failure behavior.
10. Ensure reports, telemetry, and logs omit raw PII and credentials.

## Experimental spaCy CPU

`:spacy_cpu` uses a local Rust executable and a hash-verified spaCy export on
Apple Silicon macOS or glibc Linux ARM64/x86-64. Linux requires OpenBLAS and PCRE2
shared libraries. It does not require Nx, Bumblebee, or Python at inference.
See [spaCy CPU](spacy-cpu.md) for build, provisioning, ownership, and limits.
