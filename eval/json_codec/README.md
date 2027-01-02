# Jason and Elixir JSON on the Efficient profile

This local A/B comparison requires Elixir 1.18+, OTP 27+, Python 3, compiled
development dependencies, the [installed Efficient model](../../docs/efficient.md)
and the prepared Gretel held-out file from [the evaluation](../efficient/README.md)
at `.cache/efficient/gretel/heldout.json`. It checks the pinned digest before
using the file. Run from the repository root with the host otherwise idle.

```sh
sh eval/json_codec/run.sh
```

Pass a directory as the first argument to override `eval/reports/json_codec`.
The command writes raw metrics per VM, `replay.json` and `summary.json`.
Each pair lists Jason first and JSON second in the summary, regardless of
execution order. Positive percentage changes mean higher values with JSON.
The summary checks build metadata, corpus hashes and complete result
fingerprints within each action and worker count.

## End-to-end comparison

Eight pairs per worker count alternate codec order. Each VM recompiles
`Obscura.Spacy.Serving` in memory, substituting only the codec for its three
calls. The native worker and model stay fixed. One caller per worker runs
the public API with telemetry and source text inclusion disabled.

- Analyze all 5,000 Gretel held-out documents.
- Redact the 192-document length-stratified release sample five times,
  following [the redaction performance script](../redaction_coverage/performance.exs).

Each phase warms up with 128 calls. Latency measures the API call alone.
Throughput includes task setup, splitting inputs and hashing results.
BEAM memory and process RSS are sampled every 50 ms, so brief peaks can be
missed. The native metric sums each worker's lifetime RSS high-water mark,
including warm-up and prior phases. Shared pages may count multiple times.
The pool process is also measured after forced GC outside each timed phase.

## Codec replay

A separate VM captures the native worker's responses in memory and checks
exact equality for both codecs before timing twelve alternating pairs.
Cases include request encoding, response decoding, compact JSONL prediction
row encoding and full Gretel file decoding. Per-operation times are batch
averages. Each pass discards its outputs. The dataset case excludes file I/O.

The request case uses `encode_to_iodata!/1` for both codecs, matching the
Efficient worker. Only the untimed equality check flattens the encoded
requests. Request sizes count payload bytes and exclude the newline added
when sending to the worker. Earlier runs timed `encode!/1` and included
the cost of producing a contiguous binary.

A separate Erlang [call_memory trace](https://www.erlang.org/doc/apps/kernel/trace.html#info/3)
counts allocated heap words within each codec operation including the wrapper.
Bytes are cumulative allocation per operation, excluding off-heap binary
payloads. They are distinct from live memory and OS RSS. The retention check
counts text fields whose backing binary is as large as the original file.

This is a local comparison on synthetic benchmark data. It does not exercise
the release soak, failure recovery, cold startup or the full platform matrix.

## String copying comparison

```sh
sh eval/json_codec/run_copy.sh
```

The copy experiment writes to `eval/reports/json_copy` by default. It runs
eight balanced rounds with four configurations per worker count, each in
a fresh VM. Each configuration uses the same encoder and decoder family
for the native protocol. The input and reply decoders use either defaults
or the copy options below. All files stay local.

| Codec | Copying decoder |
| --- | --- |
| Jason | `Jason.decode(data, strings: :copy)` |
| JSON | `JSON.decode(data, nil, string: &:binary.copy/1)` with an empty remainder check |

Unlike the original run, which manually detached texts, each decoder reads
a complete batch before the workload. A temporary task hands only the text
list to the caller and exits. The analysis input is the full Gretel file.
For redaction we serialize the same 192 release texts as one compact JSON
array and reuse the decoded texts for five passes. Input preparation happens
before the pool starts. The analysis and redaction phases run in that order
in each VM. Memory sampling covers the warmed workloads. Both batch lists
can be live in the VM, so peak memory is specific to this harness.

In the summary, `requests_per_s` excludes the initial input decode.
`with_decode_per_s` includes one timed input decode added to the measured
workload time. Neither includes reading the file or building the test data.
`effect` compares copying to default within each codec and round.

Two controls help interpret the end-to-end results.

- `replay.exs` times each decoder on the Gretel file and on 5,000 actual
  worker replies. The retention check passes only the decoded texts to a
  fresh task and measures process memory and distinct off-heap binary sizes
  after forcing GC. A shared buffer is counted once, using the unique binary
  identifiers returned by `Process.info/2`. Neither peak RSS nor the total
  volume of allocations can be inferred from these retained bytes.
- `batch.exs` leaves the production worker protocol on native JSON defaults.
  Only the decoder for the incoming redaction batch varies. A single
  prepared worker serves eight balanced timing rounds and four separate
  GC tracing rounds. Timings are per public API call. GC measurements
  cover the calling task including result hashing and exclude warm-up.
  Each output fingerprint must match the main one-worker run.

## Efficient runtime soak

```sh
sh eval/json_codec/run_soak.sh
```

Allow about 21 minutes on a machine with the offline Efficient model, the
Generated Large held-out dataset and Python 3. The optional arguments are an
output directory (default `eval/reports/efficient_soak`) and a baseline Git
revision (default `23156c0`). Read `report.md` there for the comparison and
the individual JSON files for samples and source hashes.

Each run compiles the four affected runtime modules in memory from the
baseline revision or working tree. Everything else, including the loader,
stays fixed. The measured path is `Obscura.redact/2`, which exercises the
serving pool and anonymizer. It does not use the vaults. Jason decodes the
same compact array once before timing with default string handling so
borrowed inputs reach both versions. The default baseline uses Jason for
worker messages. To isolate the native JSON migration from the earlier
allocation optimizations, use `67b80fb` as the baseline.

Each fresh VM runs one caller per worker, warms up for ten seconds and
measures five minutes. The one-worker pair runs baseline first and the
four-worker pair runs baseline last. A separate correctness pass hashes
complete results. Any request error, worker failure, PID change or digest
mismatch fails the experiment.

The soak measures VM-wide collections and reclaimed words, latency,
throughput and ten-second samples of memory and RSS. Separate passes trace
GC per role and measure off-heap binaries held by a consumer that retains
one unchanged output per batch. The latter check also includes caller-side
`strings: :copy`. These diagnostics are outside the timed intervals.
