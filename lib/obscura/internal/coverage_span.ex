defmodule Obscura.Internal.CoverageSpan do
  @moduledoc false

  # A recognizer can require protection without asserting an entity for
  # these bytes. No score, value, metadata, route or operator travels here.
  @enforce_keys [:byte_start, :byte_end]
  defstruct [:byte_start, :byte_end]

  @type t :: %__MODULE__{byte_start: non_neg_integer(), byte_end: pos_integer()}

  def new(first, last), do: %__MODULE__{byte_start: first, byte_end: last}

  def valid?([], _), do: true

  def valid?([%__MODULE__{byte_start: a, byte_end: b} = span | rest], text)
      when map_size(span) == 3 and is_integer(a) and is_integer(b) and
             a >= 0 and a < b and b <= byte_size(text) do
    boundary?(text, a) and boundary?(text, b) and valid?(rest, text)
  end

  def valid?(_, _), do: false

  # Input.validate_text/1 has already checked UTF-8. Continuation bytes
  # are the only offsets at which a replacement would split a code point.
  defp boundary?(text, pos),
    do: pos == byte_size(text) or :binary.at(text, pos) not in 128..191

  # A policy selects the labels to return, never the bytes to protect.
  # Carry a dropped detection's intervals on a surviving result. Only
  # source coordinates cross this boundary, never text or permissions.
  def retain([], _), do: []
  def retain(winners, accepted) when length(winners) == length(accepted), do: winners

  def retain(winners, accepted) do
    keys = MapSet.new(winners, &key/1)

    requests =
      Enum.reduce(accepted, %{}, fn span, acc ->
        if MapSet.member?(keys, key(span)) do
          add(acc, span, span.coverage)
        else
          owner = Enum.find(winners, hd(winners), &Obscura.Conflict.overlaps?(span, &1))
          add(acc, owner, [new(span.byte_start, span.byte_end) | span.coverage])
        end
      end)

    Enum.map(winners, fn span ->
      %{span | coverage: union(Map.get(requests, key(span), []))}
    end)
  end

  defp key(result), do: {result.byte_start, result.byte_end, result.entity}
  defp add(acc, _, []), do: acc
  defp add(acc, owner, ranges), do: Map.update(acc, key(owner), ranges, &(ranges ++ &1))

  def union(ranges) do
    ranges
    |> Enum.sort_by(& &1.byte_start)
    |> Enum.reduce([], &join/2)
    |> Enum.reverse()
  end

  defp join(span, [head | rest]) when span.byte_start <= head.byte_end,
    do: [new(head.byte_start, max(head.byte_end, span.byte_end)) | rest]

  defp join(span, ranges), do: [span | ranges]
end
