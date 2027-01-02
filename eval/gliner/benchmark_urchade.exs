# Run in a fresh VM per worker count. See eval/gliner/README.md.
defmodule UrchadeBenchmark do
  alias Obscura.Eval.Metrics
  alias Obscura.Eval.Operational.{Dataset, ResourceSampler, Statistics}

  @datasets [
    generated_large_template_heldout: 48,
    synth_dataset_v2_all: 108,
    nemotron_pii_test_subset_all: 36
  ]

  def run([count, output]) when count in ["1", "4"] do
    profile = :hybrid_gliner_urchade
    workers = String.to_integer(count)
    {:ok, descriptor} = Obscura.Profile.fetch(profile)
    {samples, subset, selections} = corpus(profile)
    dir = System.fetch_env!("OBSCURA_GLINER_URCHADE_MODEL_DIR")
    model = verify_gliner!(dir)

    {prep_us, {:ok, runtime}} =
      :timer.tc(fn -> Obscura.Profile.prepare(profile, model_dir: dir) end)

    %{execution_providers: [:cpu], runtime_module: Ortex} = serving = runtime.resources.gliner
    true = serving.paths.onnx_path == Path.join(dir, "model.onnx")
    opts = [profile: runtime, include_text: false, telemetry: false]
    {first_us, {:ok, _}} = :timer.tc(fn -> Obscura.analyze("Alice works in Paris.", opts) end)
    # Warm both public APIs before the measured batches.
    batch(Enum.take(subset, 32), workers, :redact, opts)
    {analysis, spans} = measure(samples, workers, :analyze, opts)
    {redaction, outputs} = measure(subset, workers, :redact, opts)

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
      backend: :ortex,
      profile: profile,
      workers: workers,
      models: %{gliner: Map.put(model, :config_hash, hash(serving.config))},
      versions:
        Map.new([:nx, :bumblebee, :axon, :ortex], &{&1, to_string(Application.spec(&1, :vsn))}),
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

    # Optional paired score comparison, aligned by input, entity and offsets.
    if System.get_env("OBSCURA_GLINER_BENCH_SCORES") == "1" do
      scores =
        for matches <- spans,
            {_, _, _, score} <-
              Enum.sort(for m <- matches, do: {m.entity, m.byte_start, m.byte_end, m.score}),
            do: score

      File.write!(output <> ".scores", JSON.encode!(scores))
    end

    File.write!(output, JSON.encode!(result) <> "\n")
  end

  defp verify_gliner!(dir) do
    reference = File.read!("eval/gliner/urchade-export-reference.json") |> JSON.decode!()
    files = reference["export"]["files"]

    for name <- ["model.onnx", "tokenizer.json", "gliner_config.json"] do
      verify_file!(dir, name, Map.fetch!(files, name))
    end

    %{
      model: reference["model"]["id"],
      revision: reference["model"]["revision"],
      weights: files["model.onnx"]
    }
  end

  defp verify_file!(dir, name, expected) do
    digest =
      dir
      |> Path.join(name)
      |> File.stream!(1024 * 1024)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()
      |> Base.encode16(case: :lower)

    if digest != expected, do: raise("Unexpected model file: #{name}")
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

  defp hash(term),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic])) |> Base.encode16()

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

  defp measure(rows, workers, api, opts) do
    :erlang.garbage_collect()
    {:ok, sampler} = ResourceSampler.start_link(interval: 50)
    {g0, w0, _} = :erlang.statistics(:garbage_collection)
    {elapsed, data} = :timer.tc(fn -> batch(rows, workers, api, opts) end)
    {g1, w1, _} = :erlang.statistics(:garbage_collection)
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
      samples: sampler_data.sample_count
    }

    IO.inspect({api, metrics.rps, metrics.latency_us.p95})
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
end

UrchadeBenchmark.run(System.argv())
