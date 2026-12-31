defmodule Obscura.Recognizer.Batch do
  @moduledoc false

  @spec run_many([input], (input -> {:ok, [term()]} | {:error, term()})) ::
          {:ok, [[term()]]} | {:error, term()}
        when input: term()
  def run_many(inputs, runner) when is_list(inputs) and is_function(runner, 1) do
    inputs
    |> Enum.reduce_while({:ok, []}, fn input, {:ok, rows} ->
      case runner.(input) do
        {:ok, outputs} -> {:cont, {:ok, [outputs | rows]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> then(fn
      {:ok, rows} -> {:ok, Enum.reverse(rows)}
      {:error, reason} -> {:error, reason}
    end)
  end
end
