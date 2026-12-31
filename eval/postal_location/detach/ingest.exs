defmodule PostalBatchInput do
  @moduledoc false

  # Run in the owner, before a Task closure can capture the original rows.
  # The older checkouts lack detach_text/1 and always take the raw path.
  def prepare(data, []), do: {data, %{}}

  def prepare(data, ["--detach"]) do
    detach = Function.capture(Obscura.Input, :detach_text, 1)

    Enum.reduce(data, {%{}, %{}}, fn {name, rows}, {datasets, costs} ->
      start = System.monotonic_time()
      prepared = for [text, gold] <- rows, do: [detach.(text), gold]
      ns = System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
      {Map.put(datasets, name, prepared), Map.put(costs, name, ns)}
    end)
  end
end
