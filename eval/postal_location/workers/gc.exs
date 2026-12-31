defmodule PostalBatchGC do
  @moduledoc false

  def run do
    rows = IO.read(:stdio, :eof) |> Jason.decode!()
    {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(:fast)
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      results =
        for {name, profile} <- [fast: :fast, efficient: runtime], into: %{} do
          opts = [profile: profile, entities: entities, include_text: false, telemetry: false]
          {name, trace_batch(rows, opts, &redact/2)}
        end

      IO.write(Jason.encode!(results))
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  # Mirror the previous batch caller. Instrumentation can itself change the
  # worker heap, so keep these diagnostics separate from the benchmark.
  defp trace_batch(rows, opts, call) do
    parent = self()

    task =
      Task.async(fn ->
        for [text, _] <- Enum.take(rows, 60), do: call.(text, opts)

        :erlang.trace(self(), true, [:garbage_collection, :monotonic_timestamp, {:tracer, parent}])

        for [text, _] <- rows, do: call.(text, opts)
      end)

    timings = Task.await(task, :infinity)
    pid = task.pid
    ref = :erlang.trace_delivered(pid)
    events = collect(pid, ref, [])

    elapsed =
      events
      |> Enum.chunk_every(2)
      |> Enum.map(fn
        [{:gc_major_start, a}, {:gc_major_end, b}] -> b - a
        [{:gc_minor_start, a}, {:gc_minor_end, b}] -> b - a
      end)
      |> Enum.sum()

    %{
      calls: length(timings),
      gc_ns: System.convert_time_unit(elapsed, :native, :nanosecond),
      major: Enum.count(events, &(elem(&1, 0) == :gc_major_start)),
      minor: Enum.count(events, &(elem(&1, 0) == :gc_minor_start))
    }
  end

  defp collect(pid, ref, acc) do
    receive do
      {:trace_ts, ^pid, event, _, ts} -> collect(pid, ref, [{event, ts} | acc])
      {:trace_delivered, ^pid, ^ref} -> Enum.reverse(acc)
    end
  end

  defp redact(text, opts) do
    start = System.monotonic_time()
    {:ok, %{status: :ran}} = Obscura.redact(text, opts)
    System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
  end
end

PostalBatchGC.run()
