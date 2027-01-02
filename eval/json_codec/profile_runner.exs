Code.require_file("copy.exs", __DIR__)

# Each invocation runs in a fresh VM. Compile both variants the same way,
# changing only the three JSON calls in Serving, without writing any BEAMs.
defmodule CodecProfile do
  alias Obscura.Eval.Operational.{Dataset, ResourceSampler}
  alias Obscura.Spacy.{Assets, Serving}

  def run(codec, workers, path, mode) when codec in ["Jason", "JSON"] and workers in [1, 4] do
    source = "lib/obscura/spacy/serving.ex"
    body = File.read!(source)
    3 = length(Regex.scan(~r/Jason\./, body))
    Code.put_compiler_option(:ignore_module_conflict, true)
    variant = String.replace(body, "Jason.", codec <> ".")

    variant =
      if mode == "copy" do
        String.replace(variant, codec <> ".decode(line)", "CodecCopy.decode(#{codec}, line)")
      else
        variant
      end

    [{Serving, _}] = Code.compile_string(variant, source)

    decoder = if codec == "Jason", do: Jason, else: JSON

    inputs =
      if mode == "original" do
        %{analyze: gretel(), redact: release_sample()}
      else
        for action <- [:analyze, :redact], into: %{} do
          # Drop source buffers and parsed metadata before measuring the caller.
          job =
            Task.async(fn ->
              data = if action == :analyze, do: heldout(), else: Jason.encode!(release_sample())

              {us, {:ok, rows}} =
                :timer.tc(fn ->
                  if mode == "copy",
                    do: CodecCopy.decode(decoder, data),
                    else: decoder.decode(data)
                end)

              texts =
                if action == :analyze, do: Enum.map(rows, &Map.fetch!(&1, "text")), else: rows

              shared = Enum.count(texts, &(:binary.referenced_byte_size(&1) == byte_size(data)))
              {texts, %{decode_us: us, input_bytes: byte_size(data), shared_texts: shared}}
            end)

          {action, Task.await(job, :infinity)}
        end
      end

    {:ok, runtime} = Obscura.Profile.prepare(:efficient, workers: workers, offline: true)
    pool = runtime.resources.spacy

    try do
      opts = [profile: runtime, include_text: false, telemetry: false]

      results =
        for action <- [:analyze, :redact], into: %{} do
          input = Map.fetch!(inputs, action)
          {texts, details} = if mode == "original", do: {input, %{}}, else: input
          reps = if action == :redact, do: 5, else: 1
          execute(Enum.take(texts, 128), workers, action, opts)
          batches = List.duplicate(texts, reps) |> List.flatten()
          :erlang.garbage_collect()
          :erlang.garbage_collect(pool)
          {:ok, sampler} = ResourceSampler.start_link(interval: 50)
          {elapsed, rows} = :timer.tc(fn -> execute(batches, workers, action, opts) end)
          stats = ResourceSampler.snapshot(sampler)
          GenServer.stop(sampler)

          %{workers: ^workers, failures: 0, sum_peak_worker_rss_bytes: native} =
            Serving.status(pool)

          times = Enum.flat_map(rows, &elem(&1, 0)) |> Enum.sort()
          n = length(times)
          true = n == length(batches) and stats.sample_count > 0
          {:memory, pool_before} = Process.info(pool, :memory)
          :erlang.garbage_collect(pool)
          {:memory, pool_after} = Process.info(pool, :memory)

          {action,
           Map.merge(details, %{
             requests: n,
             unique_inputs: length(texts),
             corpus_sha256: sha(Jason.encode!(texts)),
             output_sha256: sha(Enum.map(rows, &elem(&1, 1))),
             elapsed_us: elapsed,
             requests_per_s: n * 1_000_000 / elapsed,
             p50_us: at(times, 0.5),
             p95_us: at(times, 0.95),
             p99_us: at(times, 0.99),
             mean_us: Enum.sum(times) / n,
             samples: stats.sample_count,
             beam_bytes: stats.beam,
             beam_rss_bytes: stats.os_rss,
             sum_worker_lifetime_peak_rss_bytes: native,
             pool_before_gc_bytes: pool_before,
             pool_after_gc_bytes: pool_after
           })}
        end

      {:ok, binary_hash} = Assets.sha256(Assets.paths([]).native_binary)
      {rev, 0} = System.cmd("git", ["rev-parse", "HEAD"])

      report = %{
        codec: codec,
        workers: workers,
        results: results,
        revision: String.trim(rev),
        native_sha256: binary_hash,
        model_sha256: Serving.status(pool).model_sha256,
        backend: Assets.backend(),
        elixir: System.version(),
        otp: System.otp_release(),
        arch: to_string(:erlang.system_info(:system_architecture)),
        schedulers: System.schedulers_online(),
        jason: to_string(Application.spec(:jason, :vsn)),
        source_sha256: sha(body)
      }

      report = if mode == "original", do: report, else: Map.put(report, :mode, mode)
      File.write!(path, Jason.encode!(report, pretty: true) <> "\n")

      IO.inspect(
        {mode, codec, workers, results.analyze.requests_per_s, results.redact.requests_per_s}
      )
    after
      Serving.stop(pool)
    end
  end

  defp heldout do
    bytes = File.read!(".cache/efficient/gretel/heldout.json")
    manifest = File.read!("eval/efficient/accuracy-selection.json") |> Jason.decode!()
    true = sha(bytes) == manifest["splits"]["heldout"]["prepared_sha256"]
    bytes
  end

  defp gretel do
    Enum.map(Jason.decode!(heldout()), &:binary.copy(&1["text"]))
  end

  # Match eval/redaction_coverage/performance.exs length strata and ordering.
  def release_sample do
    for {name, count} <- [
          generated_large_template_heldout: 48,
          synth_dataset_v2_all: 108,
          nemotron_pii_test_subset_all: 36
        ],
        reduce: [] do
      acc ->
        {:ok, data} = Dataset.load(name)
        sorted = Enum.sort_by(data.samples, &byte_size(&1.text))
        n = length(sorted)

        sample =
          for i <- 0..(count - 1) do
            row = Enum.fetch!(sorted, div((2 * i + 1) * n, 2 * count))
            :binary.copy(row.text)
          end

        sample ++ acc
    end
    |> Enum.sort_by(&sha/1)
  end

  defp execute(inputs, workers, action, opts) do
    for i <- 0..(workers - 1) do
      chunk = Enum.take_every(Enum.drop(inputs, i), workers)

      start_caller(chunk, action, opts)
    end
    |> Task.await_many(:infinity)
  end

  def start_caller(chunk, action, opts) do
    Task.async(fn ->
      {times, hash} =
        Enum.map_reduce(chunk, :crypto.hash_init(:sha256), fn text, acc ->
          {us, result} = :timer.tc(Obscura, action, [text, opts])

          case result do
            {:ok, value} ->
              true = is_list(value) or match?(%{status: :ran}, value)
              {us, :crypto.hash_update(acc, :erlang.term_to_binary(value, [:deterministic]))}

            _ ->
              raise "request failed"
          end
        end)

      {times, :crypto.hash_final(hash)}
    end)
  end

  defp at(times, q), do: Enum.at(times, ceil(length(times) * q) - 1)
  defp sha(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)
end
