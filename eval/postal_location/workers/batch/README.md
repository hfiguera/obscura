# Efficient and batch garbage collection on Generated Large

The [earlier comparison](../README.md) found slower Efficient redaction
when the calling process retained the input batch. Here the previous build
is `bc98e56` and the current build is `e918914`. Only the caller changes in
each experiment. The recognizers, spaCy assets and entity set stay fixed
within each build. This is a loop over individual `Obscura.redact/2` calls
in a Task. The experiment does not time `Obscura.analyze_many/2`.

## What to change

For a large JSON batch, detach the strings **before sending the batch to a
worker**. In the [original runner](../../redact.exs), changing just the
parent's decoder to `Jason.decode!(data, strings: :copy)` reduced current
Efficient latency from 348.1 to 318.2 µs per document
(−8.6%). It was faster in seven of eight rounds.
The current build took 7.8% longer than the previous build with the
default decoder. With independent strings it took 1.4% less time. Small
differences depend on run conditions. These timings exclude JSON decoding.

| Build | Decoder | Mean µs | p50 µs | p95 µs | Major GCs | Major GCs above old binary threshold | GC ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Previous | Default | 323.0 | 301.9 | 565.5 | 6 | 0 | 7.5 |
| Previous | Copy strings | 322.8 | 302.0 | 564.9 | 6 | 0 | 7.8 |
| Current | Default | 348.1 | 323.8 | 605.9 | 167 | 160 | 23.3 |
| Current | Copy strings | 318.2 | 299.0 | 557.6 | 7 | 0 | 7.1 |

Latency is the median of eight untraced trial means or percentiles. The
three separate GC traces cover the entire worker lifetime including 60
warmups. Treat the counts and elapsed GC times as diagnostics. Subtracting
them from the untraced timings would mix different measurement windows.

## Why the caller matters

- The 648 texts occupy 44,353 bytes in total. Jason's default decoder
  returned 116 as slices backed by the 97,970-byte input. Multiple texts
  keep the same source binary alive. A batch worker receives those references
  along with the input rows.
- In the worker probe, the binary virtual heap counter at the first GC
  fell from 1,423,169 to
  3,706 words with detached strings.
  This is GC accounting. The worker does not hold that many physical words
  of unique text. The first table counts major GC starts where the traced
  `bin_old_vheap_size` exceeded `bin_old_vheap_block_size`.
- Different allocation sequences change when this state is reached.
  Raising just the binary threshold in a dedicated test worker and detaching
  input strings independently reduced collections. Keeping the source batch
  alive and copying the current text inside the loop left the pressure in
  place. The precise heap transition depends on the calling code. In the
  Efficient-only probe, even the previous build reached 165 major collections
  with full rows compared with six in the original runner.
- A separate allocation profile on copied text found
  19,708 → 19,219 BEAM heap words
  per full Efficient call. The optimized path allocates less. Traced
  `Serving.predict/2` time was 168.7 →
  166.2 µs per document, including interprocess
  communication. This is a large fixed cost in this workload, with no
  comparable increase in the isolated profile. Tracing and allocation
  counting ran separately from primary timings.

## Alternative caller configurations

The [Efficient-only probe](probe.exs) changes the caller and can shift GC
behavior in both builds. Compare rows **within this table**. The original
runner above measures the branch regression. Each entry here uses ten
untraced rounds and three separate traced rounds on the current build.
Preparation is measured in the parent per 648-document batch. It excludes
worker creation, IPC, warmup and changes made inside the worker.

| Worker input or intervention | Mean µs/doc | p95 µs/doc | Preparation µs/batch | Major GCs | Minor GCs | GC ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full rows, default decoder | 349.0 | 603.1 | 0.3 | 159 | 699 | 22.1 |
| Decode with copied strings | 319.5 | 560.5 | 643.5 | 2 | 727 | 6.9 |
| Detach only shared texts before handoff | 315.3 | 554.1 | 23.8 | 2 | 727 | 6.9 |
| Copy all texts before handoff | 316.9 | 557.4 | 49.2 | 2 | 727 | 7.1 |
| Only texts, shared backing | 375.8 | 654.2 | 21.4 | 1663 | 3351 | 43.4 |
| Only texts, independent binaries | 327.1 | 579.6 | 54.9 | 15 | 2926 | 13.8 |
| Copy inside the worker loop | 345.6 | 617.9 | 0.3 | 158 | 692 | 22.3 |
| Force one GC after warmup | 352.7 | 619.8 | 0.3 | 203 | 522 | 25.0 |
| Minimum heap 32,768 words | 314.4 | 554.4 | 0.3 | 1 | 300 | 5.5 |
| Minimum binary virtual heap 2,097,152 words | 314.4 | 553.3 | 0.4 | 2 | 727 | 7.0 |

In the text-only case, removing annotations alone reduced the row term
from 31,759 to 6,415 words while leaving the original backing binary live.
The worker collected much more frequently. This explains why simply dropping
the annotations is an unreliable fix for this workload.

Selective detachment saved about 34 µs per document here. Preparing the
whole batch took 24 µs, about 0.04 µs per document.
The decoder row charges a complete second decode as preparation. Other
rows transform already decoded data. For the inline variant, the copy
happens just outside the per-call timer, so its cost is additional.

For an already decoded batch, a selective copy in the owner can avoid
duplicating independent strings. Apply this as part of building the list
sent to the worker. Keep the original rows out of the worker closure.

```elixir
defp detach(text) do
  if byte_size(text) > 64 and :binary.referenced_byte_size(text) > byte_size(text),
    do: :binary.copy(text),
    else: text
end
```

The size guard skips small heap binaries, for which OTP 27 can report
the referenced size in bits.

Copying data can raise transient memory use while the original input is
still live. Keep both shared and independent input cases in performance checks. A
one-document-at-a-time caller already avoids carrying the batch. A larger
minimum heap may help a dedicated, bounded worker pool at a memory cost per
worker. The binary setting changes the collection threshold. Neither value
is a general default. Changing process flags inside Obscura would also
affect unrelated work in its caller. No runtime flags or recognizers changed
in the library.

## Accuracy, coverage and limits

The replay uses all 14 entities and a prepared offline Efficient CPU runtime,
default resolution, telemetry off and `include_text: false`. The scorer
checks the combined ordered SHA-256 of complete analysis and redaction
results in every layout against the [prior replay](../results.json).
All ten layouts matched on both builds, including replacement items,
source ranges and redacted output. This is a behavioral check on 648
documents. It does not establish the same timing effect for other batch
sizes, input decoders or OTP versions.

## Reproduce

Use the [worker benchmark setup](../README.md#reproduction) on two clean
compiled checkouts with the same datasets and assets. Set PREVIOUS to the
path of `bc98e56`, CURRENT to `e918914`, and WORK to a new private directory.
The recorded run used OTP 29.2.1, Elixir 1.20.5, Apple M4 Max and six
schedulers. Run from the checkout containing this report.

```sh
export MIX_ENV=test ERL_FLAGS="+S 6:6"
python3 eval/postal_location/workers/batch/study.py \
  "$PREVIOUS" "$CURRENT" "$WORK" > results.json
```

The primary comparison alternates decoder order and balances build order.
The probe rotates worker configurations and alternates build order. All
timed calls are sequential. Use `--score-only` on the same private directory
to repeat scoring. Keep the directory private. [Aggregate results](results.json)
include individual trial means, GC summaries and four allocation and serving
profiles per build.
