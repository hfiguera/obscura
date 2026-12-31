unless Code.ensure_loaded?(:tprof) do
  [tools] = Path.wildcard(Path.join(:code.root_dir(), "lib/tools-*/ebin"))
  true = Code.append_path(tools)
end

defmodule EfficientCost do
  alias Obscura.Spacy.Serving

  def run do
    [rows] = IO.read(:stdio, :eof) |> Jason.decode!(strings: :copy) |> Map.values()
    {:ok, rt} = Obscura.Profile.prepare(:efficient, offline: true)
    {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(:efficient)
    opts = [profile: rt, entities: entities, include_text: false, telemetry: false]

    try do
      texts = Enum.map(rows, &hd/1)
      Enum.each(Enum.take(texts, 60), &invoke(&1, opts))
      count = length(texts)

      config = %{
        type: :call_memory,
        pattern: [{__MODULE__, :invoke, 2}],
        report: :return,
        set_on_spawn: false
      }

      {:ok, {:call_memory, [{__MODULE__, :invoke, 2, [{_, ^count, words}]}]}} =
        :tprof.profile(fn -> Enum.each(texts, &invoke(&1, opts)) end, config)

      # Trace the elapsed time crossing the serving boundary including IPC.
      mfa = {Serving, :predict, 2}
      1 = :erlang.trace_pattern(mfa, [{:_, [], [{:return_trace}]}], [:local])
      parent = self()

      task =
        Task.async(fn ->
          :erlang.trace(self(), true, [:call, :arity, :monotonic_timestamp, {:tracer, parent}])

          for text <- texts do
            t = System.monotonic_time()
            invoke(text, opts)
            System.monotonic_time() - t
          end
        end)

      ns = Task.await(task, :infinity)
      pid = task.pid
      ref = :erlang.trace_delivered(pid)

      receive do
        {:trace_delivered, ^pid, ^ref} -> :ok
      end

      :erlang.trace_pattern(mfa, false, [:local])
      # Consume traces in memory. No text or predictions leave the VM.
      elapsed =
        for _ <- texts do
          receive do
            {:trace_ts, ^pid, :call, ^mfa, a} ->
              receive do
                {:trace_ts, ^pid, :return_from, ^mfa, _, b} -> b - a
              after
                0 -> raise "missing prediction return"
              end
          after
            0 -> raise "missing prediction call"
          end
        end

      IO.write(
        Jason.encode!(%{
          calls: count,
          words: words,
          serving_ns: System.convert_time_unit(Enum.sum(elapsed), :native, :nanosecond),
          total_ns: System.convert_time_unit(Enum.sum(ns), :native, :nanosecond)
        })
      )
    after
      Serving.stop(rt.resources.spacy)
    end
  end

  def invoke(text, opts) do
    {:ok, %{status: :ran}} = Obscura.redact(text, opts)
    :ok
  end
end

EfficientCost.run()
