# Experimental profiles

These profiles are for evaluation. Their behavior and availability may
change. Use the [stable profiles](profiles.md) for a supported contract.

| Profile | Use it to evaluate |
| --- | --- |
| `:hybrid_gliner_urchade` | General recognition with a CPU-only ONNX model |
| `:spacy_cpu` | The earlier English CPU model boundary rules |
| `:openmed_pii` | A specialist model without built-in rules |

## Urchade GLiNER CPU (Experimental)

`:hybrid_gliner_urchade` combines deterministic structured PII recognition
with `urchade/gliner_multi_pii-v1` for person, location, and organization. It
uses Ortex CPU by default and does not require a GPU or Nx accelerator backend.
Follow the [export and dependency instructions](optional-dependencies-and-assets.md#urchade-gliner-multi-pii)
before preparing the local bundle.

```elixir
{:ok, runtime} =
  Obscura.Profile.prepare(:hybrid_gliner_urchade,
    model_dir: ".cache/gliner/urchade-gliner-multi-pii-v1"
  )

{:ok, detections} =
  Obscura.analyze("Rachel works at Google in Paris.", profile: runtime)
```

This is the publicly recommended experimental CPU-only general NER option when
an accelerator is unavailable or the terms of the OntoNotes-trained TNER asset
prevent using `:balanced`. It is not the accuracy leader. Its exact F1 was `0.7209`,
`0.6843`, and `0.4855` on the three shared datasets, compared with `0.7878`,
`0.8388`, and `0.6954` for `:balanced`. Adapter parity passed, but the model
produced materially weaker person/location quality and more false positives.

CPU characterization measured roughly `14.39 ms` mean and `25.94 ms` p95 at
concurrency `1` on a 32-sample length-stratified heldout subset. That result is
candidate characterization, not a promoted full operational matrix. CoreML is
not recommended for the current dynamic ONNX graph because most operations
fall back to CPU and measured latency was substantially worse.

## spaCy CPU (Experimental)

`:spacy_cpu` adds the pinned spaCy NER-only model to deterministic recognition,
using a Python-free Rust executable on Apple Silicon macOS or glibc Linux
ARM64/x86-64. It contributes person/location spans; `:balanced` remains the
general accuracy recommendation.
Prepare the local executable and assets explicitly, then retain the bounded
worker pool through `Obscura.Profile.prepare/2` or a supervised preparer. See
[spaCy CPU setup and lifecycle](spacy-cpu.md) for the complete API and measurements.

## OpenMed PII (Experimental)

`:openmed_pii` is model-only by design. It does not add deterministic built-ins
to Privacy Filter predictions. Follow the [checkpoint setup](optional-dependencies-and-assets.md#native-privacy-filter)
before preparing the runtime.

```elixir
clinical_text = "Patient Ada Lovelace called 415-555-0199."

{:ok, runtime} =
  Obscura.Profile.prepare(:openmed_pii,
    checkpoint: ".cache/privacy-filter/openmed-nemotron-v2",
    backend: :emily,
    emily_fallback: :raise
  )

{:ok, detections} = Obscura.analyze(clinical_text, profile: runtime)
```

Validate a checkpoint before preparation:

```sh
mix obscura.privacy_filter.checkpoint \
  --checkpoint .cache/privacy-filter/openmed-nemotron-v2
```

This alias is experimental and not a general recommendation. The model's
license metadata is not a clear production grant. Review upstream terms before
deployment or redistribution.

On the measured Apple M4 Max, use `:openmed_pii` only behind a bounded queue.
For short broad inputs, concurrency `4` is a reasonable throughput starting
point. For Nemotron-style long inputs, concurrency `2` was the best measured
throughput/latency compromise: `1.38` req/s with p95 about `2.83` seconds.
Concurrency `4` reduced throughput to `1.21` req/s and raised p95 to about
`6.67` seconds. The profile also showed large transient Emily allocator and
process-RSS peaks. Retained-memory growth remains inconclusive.
