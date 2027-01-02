# One fresh VM per backend, profile and caller count. See README.md.
defmodule MLXComparison do
  alias Obscura.Eval.Metrics
  alias Obscura.Eval.Operational.{Dataset, ResourceSampler, Statistics}

  @compile {:no_warn_undefined, [Emily.Memory, EMLX]}
  @datasets [
    generated_large_template_heldout: 48,
    synth_dataset_v2_all: 108,
    nemotron_pii_test_subset_all: 36
  ]

  def run([name, count, output]), do: run([name, count, output, "full"])

  def run([name, count, output, mode]) when mode in ["full", "sample"] do
    profile = String.to_existing_atom(name)
    backend = String.to_existing_atom(System.fetch_env!("OBSCURA_REAL_MODEL_BACKEND"))
    workers = String.to_integer(count)
    true = profile in [:balanced, :accurate] and workers in [1, 4] and backend in [:emily, :emlx]

    if backend == :emily do
      Application.put_env(:emily, :native_fallback, :raise)
      System.put_env("OBSCURA_EMILY_FALLBACK", "raise")
      System.put_env("OBSCURA_EMILY_DEVICE", "gpu")
    end

    {:ok, descriptor} = Obscura.Profile.fetch(profile)
    {all, subset, selections} = corpus(profile)
    samples = if mode == "sample", do: subset, else: all

    {prep_us, {:ok, runtime}} =
      :timer.tc(fn ->
        Obscura.Profile.prepare(profile,
          real_model_backend: backend,
          offline: true,
          compile: [batch_size: 1, sequence_length: 128]
        )
      end)

    roles =
      Map.new(runtime.resources, fn {role, serving} ->
        %{actual_backend: ^backend, actual_device: :gpu, fallback_occurred: false} =
          serving.backend_metadata

        {:hf, model, options} = serving.model_spec.model
        {role, %{model: model, revision: Keyword.fetch!(options, :revision)}}
      end)

    opts = [profile: runtime, include_text: false, telemetry: false]
    {first_us, {:ok, _}} = :timer.tc(fn -> Obscura.analyze("Alice works in Paris.", opts) end)
    # Exercise both the primary recognizer and the conditional location cascade.
    batch(Enum.take(subset, 32), workers, :redact, opts)
    true = memory(backend).active > 0
    IO.inspect({profile, backend, workers, :ready, prep_us, first_us})
    {analysis, spans} = measure(samples, workers, :analyze, opts, backend)
    {redaction, outputs} = measure(subset, workers, :redact, opts, backend)

    accuracy =
      Enum.zip(samples, spans)
      |> Enum.group_by(fn {{ds, _}, _} -> ds end)
      |> Map.new(fn {ds, pairs} ->
        counts =
          Enum.reduce(pairs, {0, 0, 0}, fn {{_, row}, predictions}, {tp, fp, fnc} ->
            score =
              Metrics.score(row.spans, predictions, profile,
                supported_entities: descriptor.supported_entities
              ).strict

            {tp + score.true_positives, fp + score.false_positives, fnc + score.false_negatives}
          end)

        {ds, scores(counts)}
      end)

    normalized =
      Enum.map(spans, fn matches ->
        Enum.sort(for m <- matches, do: {m.entity, m.byte_start, m.byte_end})
      end)

    result = %{
      backend: backend,
      profile: profile,
      workers: workers,
      models: roles,
      versions:
        Map.new([:nx, :bumblebee, :axon, backend], &{&1, to_string(Application.spec(&1, :vsn))}),
      elixir: System.version(),
      otp: System.otp_release(),
      schedulers: System.schedulers_online(),
      selections: selections,
      prepare_us: prep_us,
      first_analysis_us: first_us,
      analysis: analysis,
      redaction: redaction,
      accuracy: accuracy,
      spans_sha256: hash(normalized),
      scores_sha256: hash(spans),
      redaction_sha256: hash(outputs)
    }

    # Align confidences by document, entity and offsets for paired numeric checks.
    if workers == 4 do
      scores =
        for matches <- spans,
            {_, _, _, score} <-
              Enum.sort(for m <- matches, do: {m.entity, m.byte_start, m.byte_end, m.score}),
            do: score

      File.write!(output <> ".scores", JSON.encode!(scores))
    end

    File.write!(output, JSON.encode!(result) <> "\n")

    IO.inspect(
      {:complete, profile, backend, workers, analysis.rps, redaction.rps, result.spans_sha256}
    )
  end

  defp scores({tp, fp, fnc}) do
    %{
      tp: tp,
      fp: fp,
      fn: fnc,
      precision: tp / (tp + fp),
      recall: tp / (tp + fnc),
      f1: 2 * tp / (2 * tp + fp + fnc)
    }
  end

  defp corpus(profile) do
    sets =
      for {ds, count} <- @datasets do
        {:ok, data} = Dataset.load(ds, profile: profile)
        all = Enum.map(data.samples, &{ds, &1})
        sorted = Enum.sort_by(all, fn {_, r} -> byte_size(r.text) end)

        sample =
          for i <- 0..(count - 1),
              do: Enum.at(sorted, div((2 * i + 1) * length(sorted), 2 * count))

        {all, sample, {ds, data.selection_sha256}}
      end

    mix = fn i ->
      Enum.flat_map(sets, &elem(&1, i))
      |> Enum.sort_by(fn {_, r} -> :crypto.hash(:sha256, r.text) end)
    end

    {mix.(0), mix.(1), Map.new(sets, &elem(&1, 2))}
  end

  defp measure(rows, workers, api, opts, backend) do
    :erlang.garbage_collect()
    {:ok, sampler} = ResourceSampler.start_link(interval: 50)
    reset(backend)
    {g0, w0, _} = :erlang.statistics(:garbage_collection)
    {elapsed, data} = :timer.tc(fn -> batch(rows, workers, api, opts) end)
    {g1, w1, _} = :erlang.statistics(:garbage_collection)
    mlx = memory(backend)
    sampler_data = ResourceSampler.snapshot(sampler)
    GenServer.stop(sampler)
    true = sampler_data.sample_count > 0 and length(data) == length(rows)
    {times, results} = Enum.unzip(data)
    n = length(rows)

    metrics = %{
      requests: n,
      elapsed_us: elapsed,
      rps: n * 1_000_000 / elapsed,
      latency_us: Statistics.summarize(times),
      collections_per_request: (g1 - g0) / n,
      words_per_request: (w1 - w0) / n,
      rss: sampler_data.os_rss,
      beam: sampler_data.beam,
      samples: sampler_data.sample_count,
      mlx: mlx
    }

    IO.inspect({api, metrics.rps, metrics.latency_us.p95, mlx})
    {metrics, results}
  end

  defp batch(rows, workers, api, opts) do
    true = rem(length(rows), workers) == 0
    parent = self()

    tasks =
      for i <- 0..(workers - 1) do
        shard = rows |> Enum.drop(i) |> Enum.take_every(workers)

        Task.async(fn ->
          send(parent, {:ready, self()})

          receive do
            :start ->
              Enum.map(shard, fn {_, row} ->
                {us, {:ok, result}} = :timer.tc(Obscura, api, [row.text, opts])
                {us, compact(api, result)}
              end)
          end
        end)
      end

    for %{pid: pid} <- tasks do
      receive do
        {:ready, ^pid} -> :ok
      end
    end

    for task <- tasks, do: send(task.pid, :start)
    # Both selection sizes divide evenly across the four callers.
    tasks |> Task.await_many(:infinity) |> Enum.zip() |> Enum.flat_map(&Tuple.to_list/1)
  end

  defp compact(:analyze, matches),
    do: Enum.map(matches, &Map.take(&1, [:entity, :byte_start, :byte_end, :score]))

  defp compact(:redact, %{text: text, status: :ran}), do: :crypto.hash(:sha256, text)

  defp hash(term),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic])) |> Base.encode16()

  defp reset(:emily), do: Emily.Memory.reset_peak()
  defp reset(:emlx), do: EMLX.reset_peak_memory()
  defp memory(:emily), do: Emily.Memory.stats()

  defp memory(:emlx) do
    m = EMLX.memory_info()
    %{active: m.active_memory, peak: m.peak_memory, cache: m.cache_memory}
  end
end

MLXComparison.run(System.argv())
