defmodule BatchWatch do
  @moduledoc false

  # Arm tracing in the parent so the worker body and captured arguments
  # are identical to those in an untraced run.
  def run(trace?, start) do
    tracer = spawn(fn -> trace_loop(%{}) end)
    flags = [:set_on_spawn, :garbage_collection, :monotonic_timestamp]
    if trace?, do: :erlang.trace(self(), true, [{:tracer, tracer} | flags])
    task = start.()
    if trace?, do: :erlang.trace(self(), false, flags)
    values = Task.await(task, :infinity)
    token = :erlang.trace_delivered(task.pid)

    receive do
      {:trace_delivered, _, ^token} -> :ok
    end

    send(tracer, {self(), task.pid})

    events =
      receive do
        {:events, x} -> x
      end

    %{events: events, values: values}
  end

  defp trace_loop(events) do
    receive do
      {:trace_ts, pid, ev, info, ts} ->
        item = [
          ev,
          Keyword.fetch!(info, :bin_vheap_size),
          Keyword.fetch!(info, :bin_old_vheap_size),
          Keyword.fetch!(info, :bin_old_vheap_block_size),
          System.convert_time_unit(ts, :native, :nanosecond)
        ]

        trace_loop(Map.update(events, pid, [item], &[item | &1]))

      {parent, pid} ->
        send(parent, {:events, Enum.reverse(Map.get(events, pid, []))})
    end
  end
end
