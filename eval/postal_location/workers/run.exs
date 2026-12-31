Code.require_file("../detach/ingest.exs", __DIR__)

defmodule PostalWorkerTiming do
  @moduledoc false

  def run do
    [action, first | ingestion] = System.argv()

    call =
      case action do
        "verify" -> :verify
        "redact" -> &redact/2
        "analyze" -> &analyze/2
        "many" -> &many/2
        "verify_many" -> &verify_many/2
      end

    modes = if first == "cold", do: [:cold, :warm], else: [:warm, :cold]
    data = IO.read(:stdio, :eof) |> Jason.decode!()

    {data, prep_ns} =
      if action in ["many", "verify_many"] do
        # Send the original slices. The library owns ingestion for analyze_many.
        [] = ingestion
        {Map.new(data, fn {key, rows} -> {key, chunks(rows)} end), %{}}
      else
        PostalBatchInput.prepare(data, ingestion)
      end

    {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(:fast)
    {:ok, %{supported_entities: ^entities}} = Obscura.Profile.fetch(:efficient)
    14 = length(entities)
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      jobs =
        for {name, profile} <- [fast: :fast, efficient: runtime], into: %{} do
          opts = [profile: profile, entities: entities, include_text: false, telemetry: false]
          # Prime shared code, caches and the native pool outside both measurements.
          {_, sample} = Enum.min(data)
          warmup = if call == :verify, do: &redact/2, else: call
          with_worker(opts, warmup, fn pid -> prime(pid, sample) end)

          results =
            for {ds, rows} <- data, into: %{} do
              {ds, Map.new(modes, fn mode -> {mode, measure(mode, rows, opts, call)} end)}
            end

          {name, results}
        end

      IO.write(Jason.encode!(%{entities: entities, jobs: jobs, prep_ns: prep_ns}))
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  # Separate replays ensure both operations are the first call on cold workers.
  defp measure(mode, rows, opts, :verify) do
    analysis = measure(mode, rows, opts, &Obscura.analyze/2)
    redaction = measure(mode, rows, opts, &Obscura.redact/2)

    Enum.zip_with(analysis, redaction, fn {:ok, a}, {:ok, %{status: :ran} = r} ->
      :crypto.hash(:sha256, :erlang.term_to_binary({a, r}, [:deterministic])) |> Base.encode16()
    end)
  end

  defp measure(:cold, rows, opts, call) do
    for [text, _] <- rows, do: with_worker(opts, call, &request(&1, text))
  end

  defp measure(:warm, rows, opts, call) do
    with_worker(opts, call, fn pid ->
      prime(pid, rows)
      for [text, _] <- rows, do: request(pid, text)
    end)
  end

  defp chunks(rows) do
    rows |> Enum.map(&hd/1) |> Enum.chunk_every(32) |> Enum.map(&[&1, nil])
  end

  defp prime(pid, [[texts, _] | _] = rows) when is_list(texts) do
    Enum.each(Enum.take(rows, 2), fn [batch, _] -> request(pid, batch) end)
  end

  defp prime(pid, rows) do
    Enum.each(Enum.take(rows, 60), fn [text, _] -> request(pid, text) end)
  end

  # Send one request at a time. Neither the corpus nor the timing samples
  # are ever on the worker heap. Both modes use the same receive loop.
  defp with_worker(opts, call, fun) do
    task = Task.async(fn -> loop(opts, call) end)
    result = fun.(task.pid)
    send(task.pid, :stop)
    Task.await(task, :infinity)
    result
  end

  defp request(pid, text) do
    send(pid, {self(), text})

    receive do
      {^pid, value} -> value
    end
  end

  defp loop(opts, call) do
    receive do
      {pid, text} ->
        send(pid, {self(), call.(text, opts)})
        loop(opts, call)

      :stop ->
        :ok
    end
  end

  defp many(texts, opts) do
    start = System.monotonic_time()
    {:ok, _} = Obscura.analyze_many(texts, opts)
    System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
  end

  defp verify_many(texts, opts) do
    {:ok, results} = Obscura.analyze_many(texts, opts)
    true = length(texts) == length(results)

    Enum.zip_with(texts, results, fn text, spans ->
      {:ok, r} = Obscura.anonymize(text, spans, telemetry: false)

      :crypto.hash(:sha256, :erlang.term_to_binary({spans, r}, [:deterministic]))
      |> Base.encode16()
    end)
  end

  defp analyze(text, opts) do
    start = System.monotonic_time()
    {:ok, _} = Obscura.analyze(text, opts)
    System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
  end

  defp redact(text, opts) do
    start = System.monotonic_time()
    {:ok, %{status: :ran}} = Obscura.redact(text, opts)
    System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
  end
end

PostalWorkerTiming.run()
