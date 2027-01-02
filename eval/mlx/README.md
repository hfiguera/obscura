# Emily and experimental EMLX on Apple Silicon

This compares `:balanced`, `:accurate` and [native Privacy Filter](#native-privacy-filter) locally. The experimental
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

## NER workload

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

## Native Privacy Filter

Run the experimental `:openmed_pii` comparison on an Apple Silicon host with
ample unified memory. Review the [model terms](../../docs/model-asset-licensing.md)
before acquiring OpenMed. The setup command downloads about 2.8 GB. Skip it
if the pinned checkpoint is already present.

```sh
export OBSCURA_PRIVACY_FILTER_CHECKPOINT=.cache/privacy-filter/openmed-nemotron-v2
mix obscura.privacy_filter.setup --repo OpenMed/privacy-filter-nemotron-v2 --revision 968247329d18998cc7d5338b941b52f1b2a9abd9 --checkpoint "$OBSCURA_PRIVACY_FILTER_CHECKPOINT" --download-timeout 900000
OBSCURA_REAL_MODEL_BACKEND=emily mix deps.get
OBSCURA_REAL_MODEL_BACKEND=emlx mix deps.get
sh eval/mlx/openmed.sh
python3 -B eval/mlx/summary.py eval/reports/mlx_openmed openmed_pii
```

Each of the four runs verifies the config and weight digests, native layout,
embedding backend, GPU metadata and default OpenMed policy. Use one or four
concurrent callers sharing a prepared runtime and the default GPU queue.
Both analysis and redaction use the same 192 length-stratified documents
from the three locked datasets described above. Score the analysis outputs
against the labels. Compare span and redacted output fingerprints by document
and check that worker count preserves results for each backend. The default
OpenMed score is fixed at 1.0, so these checks cannot establish numeric
equivalence between the underlying logits.

Both VMs clear reusable MLX buffers after preparation and between measured
requests when cached memory exceeds 8 GiB. The check and cleanup count toward
throughput and sit outside the individual API latency timer. The threshold
does not limit live or peak memory. The library never clears the cache on
behalf of the caller. On unified memory, report MLX peak live allocations,
end-of-phase cache and sampled process RSS separately. These runs measure a
fixed sample under this cache policy. They do not test unrestricted caches,
long-term stability or Python-original parity.

### OpenMed measurements

These local measurements used an M4 Max with 128 GiB of unified memory,
macOS 27.2.1, Elixir 1.20.5, OTP 29, Nx 1.1.0, Emily 1.4.0 and EMLX 0.6.0.
The one-worker runs each used one pass. The four-worker runs used two passes
in opposite backend order. Throughput divides total requests by total timed
seconds. The memory columns show the highest peak across both APIs and all
passes for that row.

| Workers | Backend | Analyze req/s | Redact req/s | Live MLX GiB | RSS GiB | Strict F1 |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 1 | Emily | 2.73 | 2.69 | 28.27 | 2.87 | 0.5458 |
| 1 | EMLX | 2.39 | 2.38 | 28.84 | 2.86 | 0.5471 |
| 4 | Emily | 4.02 | 3.55 | 29.09 | 3.01 | 0.5458 |
| 4 | EMLX | 3.98 | 4.16 | 28.79 | 3.02 | 0.5471 |

With four workers the analysis lead switched between passes. Emily processed
3.87 and 4.19 documents/s and EMLX processed 3.58 and 4.49. EMLX led on
redaction in both passes (3.84 and 4.54 vs 3.19 and 4.00). Its VM averaged
106 collections per analysis and 102 per redaction, compared with 86 and 82
for Emily. These short runs show substantial variation.

Results were stable within each backend. The two backends agreed on spans
and redacted text for 191 of 192 documents. EMLX recovered one additional
labeled location in a generated address, verified in two separate replays
per backend. That changes true positives from 310 to 311, with 292 false
positives on both. This sample gives little evidence of an accuracy advantage.

## Native GLiNER and Ortex CPU

Prepare the [two pinned Urchade exports](../gliner/README.md#native-urchade)
and set both model directory variables. Run `sh eval/mlx/gliner.sh` on an
Apple Silicon host with ample unified memory. The optional first argument
changes the output directory from `eval/reports/mlx_gliner`. Regenerate the
checked summary with `python3 -B eval/mlx/gliner_summary.py eval/reports/mlx_gliner`.

The harness verifies model hashes, tokenizer, config and revision, and uses
the same `:hybrid_gliner_urchade` analyzer settings throughout. It injects a
native serving for the two GPU experiments using the profile's serving builder.
The public profile continues to select Ortex CPU. All three runs include
built-in recognizers, open-class GLiNER, identical thresholds and the same
redaction pipeline. The native adapters use the same shape buckets. Ortex
uses the dynamic ONNX graph with the CPU provider.

Each combination starts a fresh VM and shares one prepared serving across
one or four callers. Run the backends in reverse order for the four-worker
pass. Warm up with one analysis and 32 redactions, then measure 2,648
analyses and 192 redactions on the locked selections described above. Strict
micro F1 requires matching the entity and both byte offsets. Compare per-document
fingerprints of the spans and redacted outputs across all three backends.

The two GPU runs use the same 8 GiB cache cleanup rule as the OpenMed
comparison. This only applies to the benchmark. The timer includes cleanup,
and individual request latencies measure just the public API. MLX peaks track
live allocations. Cache snapshots, sampled process RSS and BEAM memory
measure different, overlapping parts of unified memory. Ortex has no MLX
allocations. These measurements do not establish long-term memory stability.

For a separate comparison of cache policies, run `sh eval/mlx/gliner_cache.sh`
only on a host with ample memory. It repeats analysis and redaction on the
same 192 documents in fresh VMs with 8 and 48 GiB cleanup thresholds on
both GPU backends. The larger threshold can retain tens of GiB of reusable
buffers in addition to live allocations. The benchmark-only
`OBSCURA_GLINER_BENCH_CACHE_GIB` variable accepts `8` or `48`. To verify
both sets of runs and include the extra results in the summary, run
`python3 -B eval/mlx/gliner_summary.py eval/reports/mlx_gliner eval/reports/mlx_gliner/cache`.

### Urchade measurements

One full pass per configuration on an M4 Max with 128 GiB unified memory,
macOS 27.2.1, Elixir 1.20.5, OTP 29 and Nx 1.1.0. Versions were Emily
1.4.0, EMLX 0.6.0 and Ortex 0.1.10-obscura.1. The table uses the 8 GiB
cleanup policy on the GPU. Memory is the larger peak across phases. RSS
excludes much of the GPU footprint and cannot be used alone to rank memory use.

| Workers | Backend | Analyze req/s | Analyze p95 ms | Redact req/s | Redact p95 ms | RSS GiB | Live MLX GiB |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Ortex CPU | 24.11 | 179 | 25.04 | 156 | 3.45 | — |
| 1 | Emily GPU | 11.53 | 375 | 10.79 | 392 | 1.71 | 10.50 |
| 1 | EMLX GPU | 10.80 | 382 | 11.30 | 335 | 1.83 | 10.49 |
| 4 | Ortex CPU | 29.47 | 503 | 29.94 | 425 | 3.64 | — |
| 4 | Emily GPU | 11.92 | 1069 | 12.67 | 903 | 1.79 | 10.51 |
| 4 | EMLX GPU | 11.77 | 1012 | 11.87 | 1028 | 1.86 | 10.94 |

Across all six runs the normalized spans matched for every document, as
did every redacted output. Strict pooled precision was 66.83%, recall 64.51%
and F1 65.65% (4,685 true positives, 2,325 false positives and 2,578 false
negatives). Per-dataset F1 was 71.79% for generated held-out, 66.83% for
Synth V2 and 60.47% for Nemotron. These are hybrid analyzer scores.

Ortex CPU had the highest throughput and lowest p95 latency at each worker
count. With four callers, both GPU runs averaged about 11.6 VM garbage
collections per analysis. EMLX reclaimed 6.4 MiB of BEAM heap words per
analysis and Emily reclaimed 16.5 MiB. Ortex averaged 2.3 collections and
0.9 MiB reclaimed. The counters include the measurement harness.

### Urchade cache comparison

In separate passes with 192 analyses followed by 192 redactions, more cache
reuse improved throughput for both GPU adapters. The table shows redactions
per second and the cache remaining after redaction. Even at the higher
threshold, live MLX peaks were about 10.5 GiB, separate from cached buffers.

| Workers | Backend | Redact/s at 8 GiB | Redact/s at 48 GiB | End cache at 8 GiB | End cache at 48 GiB |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Emily | 12.33 | 14.74 | 2.10 GiB | 33.04 GiB |
| 1 | EMLX | 14.67 | 17.51 | 3.85 GiB | 36.60 GiB |
| 4 | Emily | 12.93 | 13.88 | 0.52 GiB | 33.05 GiB |
| 4 | EMLX | 13.23 | 16.08 | 0.96 GiB | 36.60 GiB |

All eight passes agreed on the sample's normalized spans and redacted
outputs. Compare rates within this table because the preceding analysis
workload differs from the full-corpus runs.
