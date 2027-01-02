Code.require_file("workload.exs", __DIR__)

# One fresh VM per backend, profile and caller count. See README.md.
defmodule MLXComparison do
  alias Obscura.Eval.Metrics
  alias Obscura.Eval.Operational.{ResourceSampler, Statistics}

  import MLXWorkload

  def run([name, count, output]), do: run([name, count, output, "full"])

  def run([name, count, output, mode]) when mode in ["full", "sample"] do
    profile = String.to_existing_atom(name)
    backend = backend(profile)
    workers = String.to_integer(count)

    true =
      profile in [:balanced, :accurate, :openmed_pii, :hybrid_gliner_urchade] and
        workers in [1, 4]

    {:ok, descriptor} = Obscura.Profile.fetch(profile)
    {all, subset, selections} = corpus(profile)
    samples = if mode == "sample", do: subset, else: all

    {prep_us, roles, opts} = prepare(profile, backend, [])
    trim_cache(cache_threshold(profile, backend), backend)
    {first_us, {:ok, _}} = :timer.tc(fn -> Obscura.analyze("Alice works in Paris.", opts) end)
    # Warm both public APIs before the measured batches.
    batch(Enum.take(subset, 32), workers, :redact, opts, backend)
    true = backend == :ortex or memory(backend).active > 0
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
      mode: mode,
      cache_trim_threshold: cache_threshold(profile, backend),
      prepare_us: prep_us,
      first_analysis_us: first_us,
      analysis: analysis,
      redaction: redaction,
      accuracy: accuracy,
      spans_sha256: hash(normalized),
      scores_sha256: hash(spans),
      redaction_sha256: hash(outputs)
    }

    if profile in [:openmed_pii, :hybrid_gliner_urchade] do
      File.write!(
        output <> ".pairs",
        JSON.encode!(%{
          spans: Enum.map(normalized, &hash/1),
          redactions: Enum.map(outputs, &hash/1)
        })
      )
    end

    # Align confidences by document, entity and offsets for paired numeric checks.
    if workers == 4 and profile in [:balanced, :accurate] do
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

  defp backend(:hybrid_gliner_urchade) do
    case {System.get_env("OBSCURA_GLINER_ORTEX"), System.get_env("OBSCURA_GLINER_NATIVE_BACKEND")} do
      {"1", nil} -> :ortex
      {nil, "emily"} -> :emily
      {nil, "emlx"} -> :emlx
    end
  end

  defp backend(_) do
    case System.fetch_env!("OBSCURA_REAL_MODEL_BACKEND") do
      "emily" -> :emily
      "emlx" -> :emlx
    end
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

  defp measure(rows, workers, api, opts, backend) do
    :erlang.garbage_collect()
    {:ok, sampler} = ResourceSampler.start_link(interval: 50)
    reset(backend)
    {g0, w0, _} = :erlang.statistics(:garbage_collection)
    {elapsed, data} = :timer.tc(fn -> batch(rows, workers, api, opts, backend) end)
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

  defp batch(rows, workers, api, opts, backend) do
    true = rem(length(rows), workers) == 0
    parent = self()
    threshold = cache_threshold(opts[:profile].profile, backend)

    tasks =
      for i <- 0..(workers - 1) do
        shard = rows |> Enum.drop(i) |> Enum.take_every(workers)

        Task.async(fn ->
          send(parent, {:ready, self()})

          receive do
            :start ->
              Enum.map(shard, fn {_, row} ->
                {us, {:ok, result}} = :timer.tc(Obscura, api, [row.text, opts])
                trim_cache(threshold, backend)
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
end

MLXComparison.run(System.argv())
