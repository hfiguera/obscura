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

Run the native parity test:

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

## Native Urchade

After the pinned ONNX export above, reuse its tokenizer, configuration and
cached checkpoint. In the same Python environment, export the native weights
and record a Python reference trace. The native adapter loads Safetensors
directly and does not need ONNX Runtime during inference.

```sh
export OBSCURA_GLINER_URCHADE_MODEL_DIR="$HOME/.cache/obscura/urchade-gliner-multi-pii-v1"
export OBSCURA_GLINER_NATIVE_MODEL_DIR=.cache/gliner-urchade-native
export OBSCURA_GLINER_NATIVE_ORACLE_DIR=.cache/gliner-native-full-parity
python eval/gliner/export_urchade_native.py --tokenizer-dir "$OBSCURA_GLINER_URCHADE_MODEL_DIR" --output-dir "$OBSCURA_GLINER_NATIVE_MODEL_DIR"
python eval/gliner/native_spikes/generate_full_oracle.py --output-dir "$OBSCURA_GLINER_NATIVE_ORACLE_DIR"
```

Use a fresh VM for each backend. The EMLX flag includes both EMLX and
Tokenizers. The original native flag selects Emily. Both native runs compare
all 12 encoder layers and the head with Python, then check logits and decoded
spans against the ONNX reference cases.

```sh
OBSCURA_GLINER_NATIVE_BACKEND=emlx mix deps.get
OBSCURA_GLINER_NATIVE_BACKEND=emlx mix test.experimental --suite gliner_native
OBSCURA_GLINER_NATIVE=1 mix deps.get
OBSCURA_GLINER_NATIVE=1 mix test.experimental --suite gliner_native
OBSCURA_GLINER_ORTEX=1 mix deps.get
OBSCURA_GLINER_ORTEX=1 mix test.experimental --suite gliner_urchade
sh eval/mlx/gliner.sh
```

See the [three-backend workload](../mlx/README.md#native-gliner-and-ortex-cpu)
for measurement details.
