# Emily and experimental EMLX on Apple Silicon

This is a local comparison for `:balanced` and `:accurate`. The experimental
results have no effect on release gates. Run on a quiet Apple Silicon Mac
with Python 3, the [optional dependencies](../../docs/optional-dependencies-and-assets.md),
and both [models cached](../../docs/hybrid-setup.md). Use the repository's
pinned datasets and the default EMLX 0.6.0 native build on macOS 26.2+.

```sh
OBSCURA_REAL_MODEL_BACKEND=emily mix deps.get
OBSCURA_REAL_MODEL_BACKEND=emlx mix deps.get
sh eval/mlx/run.sh
```

The first argument to the shell script overrides the output directory
`eval/reports/mlx_comparison`. Each run starts a fresh VM with one backend.
The script reverses backend order between pairs and produces per-run JSON,
numeric confidence files for the four-worker pairs, and a checked summary.
Recompute it with `python3 -B eval/mlx/summary.py eval/reports/mlx_comparison`.
To repeat one cell, use the same directory or a new directory that exists.

```sh
OBSCURA_REAL_MODEL_BACKEND=emlx mix run eval/mlx/compare.exs balanced 4 eval/reports/mlx_comparison/emlx-balanced-4.json
```

## Workload

- Prepare offline with batch size 1 and sequence length 128. Both profiles
  use TNER. Accurate also loads Jean-Baptiste for the conditional location
  pass. Check the selected Nx backend and GPU device for every serving, set
  Emily's regular and native fallbacks to raise, and check for active MLX
  allocations after warm-up. This checks configuration and allocator use.
  It does not measure hardware utilization or trace each kernel.
- Use one prepared runtime shared by one or four concurrent BEAM tasks with
  the default backend queues. Each task makes synchronous calls on a
  round-robin shard. Warm up with one analysis and 32 redactions.
- Time `Obscura.analyze/2` on all 2,648 labeled documents in the locked
  operational selections. Time `Obscura.redact/2` separately on the same
  192 length-stratified examples used by the
  [redaction benchmark](../redaction_coverage/performance.exs). Generated
  contributes 648/48, Synth V2 contributes 1,500/108 and Nemotron contributes
  500/36. Order each workload by SHA-256 of the text. Disable source text in
  matches and request telemetry. No input or redacted text is saved.
- Throughput includes task startup, sharding, collecting compact results and
  hashing redacted output. Latencies cover the public API calls alone.
  Preparation, warm-up and scoring are outside both timed phases.
- Sample process RSS and BEAM memory every 50 ms. Short spikes may be missed.
  Reset the MLX peak before each phase and read the backend's own counters.
  MLX, BEAM and RSS cover overlapping memory on unified-memory machines.
  Never sum them. GC counts and reclaimed words include the whole VM,
  including the sampler and harness. These are fixed-workload measurements.
  They do not establish long-term cache growth or memory stability.
- Compute strict micro precision, recall and F1 with `Obscura.Eval.Metrics`,
  counting all predictions and supported reference spans. Entity and both byte
  offsets must match. Compare normalized prediction and redacted output
  fingerprints within each profile. Check ordered scored predictions across
  worker counts and compare confidence values across backends after aligning
  by document, entity and offsets. Identical decisions at the tested thresholds
  can still mask small differences in confidence.

## Four-worker sensitivity check

To check for order effects, rerun the two full `:balanced` four-worker
cases in reverse order in a separate directory. For a shorter comparison,
use `sample` as the last argument. It limits analysis to the same 192
documents as redaction. Keep those timings separate from the full corpus.

```sh
out=eval/reports/mlx_comparison/alternating
mkdir -p "$out"
i=0
for backend in emily emlx emlx emily; do
  i=$((i+1))
  OBSCURA_REAL_MODEL_BACKEND="$backend" mix run eval/mlx/compare.exs balanced 4 "$out/$i-$backend.json" sample
done
```

## Five-minute end-to-end soak

Run from the repository root on an otherwise idle Apple Silicon machine
with the cached assets above.

```sh
sh eval/mlx/run_soak.sh
```

The shell script runs eight fresh VMs serially. Each runs a reference pass,
a ten-second concurrent warm-up and five minutes of measured load. Expect
roughly 43 minutes in total. The first argument overrides the output folder
(`eval/reports/mlx_soak`), and the second overrides the seconds per run.
Regenerate the report from a completed matrix with
`python3 -B eval/mlx/soak_summary.py eval/reports/mlx_soak 300`.
Rerun one case in an existing output directory with, for example,

```sh
OBSCURA_REAL_MODEL_BACKEND=emlx mix run eval/mlx/soak.exs accurate 4 300 eval/reports/mlx_soak/emlx-accurate-4.json
```

- Exercise the public `Obscura.redact/2` API, including detection and
  anonymization, on the same 192-document release sample as above. One or
  four synchronous caller processes cycle from evenly spaced offsets.
  Each shares the same offline model runtime with fixed 1 × 128 input shape.
- Emily uses the default GPU queue and allocator settings with both fallbacks
  set to raise. EMLX uses the default GPU queue for one caller. With four
  callers, `emlx_queues: 2` dispatches predictions in rotation across two
  dedicated GPU queues. Binding happens inside the inference process.
  Both Accurate models share the same queue pool. In the isolated EMLX
  VMs only, set the allocator cache target to 128 MiB after model loading.
  The soak compares these configurations together. It cannot isolate the
  individual effects of the backend, queue count and cache target.
- Compare every output against the reference pass with SHA-256 digests of
  redacted text, entities, operators, source spans and replacement spans.
  Fail on errors or mismatches. The summary checks the paired inputs,
  model revisions, software versions and per-profile output digests. This
  checks consistency on the sample. Use the full comparison for labeled F1.
- Latency covers each API call. Throughput includes output checks and
  completing the final in-flight calls. Report whole-VM GC events and
  reclaimed words per request. Once per second collect cumulative counters,
  BEAM memory, process RSS and MLX allocator statistics. Compare the first
  and last 30 in-flight samples by median. The last sample can overlap
  caller teardown and is omitted from those windows. The final active
  memory counter can fall as model references are released.
- MLX peak is the high-water mark after warm-up. Sampled RSS and BEAM
  peaks can miss transient spikes. Memory measures overlap. MLX cached
  memory can temporarily exceed its target. The results are single-run
  measurements for local investigation, separate from release soak gates.
