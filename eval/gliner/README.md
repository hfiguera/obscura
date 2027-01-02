# Urchade GLiNER Export

These tools reproducibly export `urchade/gliner_multi_pii-v1` for the optional
`Obscura.Recognizer.GLiNER.Ortex` adapter. Model assets are local runtime
inputs and must not be committed.

Create an isolated environment and export the pinned revision:

```bash
python3 -m venv .gliner-export-venv
source .gliner-export-venv/bin/activate
python -m pip install -r eval/gliner/requirements-urchade-export.lock
python eval/gliner/export_urchade.py \
  --allow-download \
  --output-dir "$HOME/.cache/obscura/urchade-gliner-multi-pii-v1"
```

The output directory contains the ONNX model, tokenizer assets, GLiNER
configuration, and `obscura_urchade_export_manifest.json`. The manifest records
immutable source revisions, source and generated asset hashes, package
versions, ONNX input/output names and shapes, and the tokenizer derivation.

## NVIDIA GLiNER PII Export

`nvidia/gliner-PII` is a separate, larger experimental checkpoint. Export its
pinned revision with:

```bash
python3 -m venv .gliner-nvidia-venv
source .gliner-nvidia-venv/bin/activate
python -m pip install -r eval/gliner/requirements-nvidia-export.lock
python eval/gliner/export_nvidia.py \
  --allow-download \
  --output-dir .cache/nvidia-gliner-export
```

Generate the Python PyTorch/ONNX parity corpus:

```bash
python eval/gliner/generate_nvidia_parity.py \
  --model-dir .cache/nvidia-gliner-export \
  --output eval/gliner/nvidia-parity-reference.json
```

Run the Ortex parity test:

```bash
OBSCURA_GLINER_ORTEX=1 \
OBSCURA_GLINER_NVIDIA_MODEL_DIR=.cache/nvidia-gliner-export \
mix test.experimental --suite gliner_nvidia
```

The source and generated hashes are in
`eval/gliner/nvidia-export-reference.json`. Do not commit the 1.78 GB ONNX
graph or checkpoint. The validation result and rejected promotion decision are
recorded in `nvidia-export-reference.json` and the generated parity artifacts.

On Apple Silicon, an x86 Rust toolchain may cross-compile Ortex incorrectly for
the arm64 BEAM. Compile the optional dependency explicitly for arm64:

```bash
OBSCURA_GLINER_ORTEX=1 \
CARGO_BUILD_TARGET=aarch64-apple-darwin \
mix deps.compile ortex --force
```

## Validate the Urchade export

Run the Ortex tensor checks and compare CPU predictions with the Python
reference using the ONNX bundle generated above.

```bash
export OBSCURA_GLINER_ORTEX=1
export OBSCURA_GLINER_URCHADE_MODEL_DIR="$HOME/.cache/obscura/urchade-gliner-multi-pii-v1"
mix deps.get
mix test.experimental --suite gliner_ortex
mix test.experimental --suite gliner_urchade
```

The public `:hybrid_gliner_urchade` profile uses Ortex CPU. See the
[historical GPU comparison](../mlx/README.md#urchade-measurements) for the
measurements behind that choice.

## CPU benchmark

Use the environment from the validation instructions above and provision the
local Nemotron PII test subset alongside the repository datasets. Run one
fresh VM at a time from the project root.

```sh
mkdir -p .cache/gliner-bench
for workers in 1 4; do
  MIX_ENV=test mix run eval/gliner/benchmark_urchade.exs "$workers" ".cache/gliner-bench/upstream-$workers.json"
done
```

To reproduce the fork baseline, use a separate checkout of `99ccbb4` with
its own build directory. Copy `benchmark_urchade.exs` to the same location
in that checkout, use the same model and dataset files, fetch the dependencies
with `OBSCURA_GLINER_ORTEX=1` and change the output prefix to `fork-`.

The harness checks the ONNX, tokenizer and config hashes. Each run prepares
one shared CPU runtime, warms it with one analysis and 32 redactions, then
measures 2,648 analyses and 192 redactions. Generated held-out contributes
648/48 requests, Synth V2 contributes 1,500/108 and Nemotron contributes
500/36. Redaction samples are stratified by input length. Both phases use
the public APIs with telemetry and matched text disabled.

Compare `selections` and `models` before comparing `spans_sha256`,
`scores_sha256` and `redaction_sha256`. The report contains counts and
fingerprints, with no source or redacted text.
Set `OBSCURA_GLINER_BENCH_SCORES=1` for an additional `.scores` file of numeric
confidence values ordered by document, entity and byte offsets. Confirm span
fingerprints match before comparing scores element by element.

### Ortex fork and upstream comparison

One pass per configuration on an Apple M4 Max with 128 GiB unified memory,
macOS 27.2.1, Elixir 1.20.5, OTP 29 and Nx 1.1.0. The fork was
`0.1.10-obscura.1` at Obscura `99ccbb4`. Upstream was
[elixir-nx/ortex at `57039814`](https://github.com/elixir-nx/ortex/tree/57039814c49ee6dbc5b6bd41c80e05064e34ce2c)
without local patches. Runs were sequential, fork first at one worker and
upstream first at four. CPU inference used the same pinned ONNX export.

| Workers | Ortex | Analyze req/s | p95 ms | Redact req/s | p95 ms | Peak RSS GiB | Peak BEAM MiB | GCs/analysis |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Fork | 24.34 | 178.8 | 24.92 | 147.7 | 3.41 | 103.9 | 3.00 |
| 1 | Upstream | 23.39 | 184.8 | 22.92 | 168.7 | 3.46 | 107.4 | 1.83 |
| 4 | Fork | 27.00 | 542.4 | 27.46 | 502.7 | 3.61 | 114.8 | 3.62 |
| 4 | Upstream | 28.92 | 511.3 | 26.41 | 497.4 | 3.61 | 117.7 | 2.48 |

All four runs matched exactly on span labels, byte offsets and redacted
outputs. Strict pooled precision was 66.83%, recall 64.51% and F1 65.65%
(4,685 true positives, 2,325 false positives and 2,578 false negatives).
Hybrid F1 was 71.79% for generated held-out, 66.83% for Synth V2 and
60.47% for Nemotron.

A separate score replay reproduced each version's confidence fingerprint
at both worker counts. Of 7,010 returned detections, 4,120 scores differed.
The mean absolute difference was 0.00000072 and the maximum was 0.0000497.
No returned score crossed 0.5, 0.6, 0.7, 0.75, 0.8, 0.85, 0.9, 0.95 or 0.99.
This check covers the detections returned at the profile defaults. Retest
custom thresholds on representative inputs before relying on exact scores.

Memory peaks are the largest samples across both measured phases at a
50 ms sampling interval. Process RSS includes native memory and overlaps
with BEAM memory. GC counts cover the whole VM, including the harness.
The short redaction phase is sensitive to run-to-run variation. These
single passes do not establish sustained memory usage or a repeatable
speed difference.
