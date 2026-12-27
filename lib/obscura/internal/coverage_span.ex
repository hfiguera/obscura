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

  # Keep requests on their own result whenever possible. A conflict may
  # discard the parent, in which case the overlapping winner carries its
  # coverage. These ranges never affect confidence, labels or ownership.
  def retain([], _), do: []

  def retain(winners, accepted) do
    requests = Enum.reject(accepted, &(&1.coverage == []))

    if requests == [] or length(winners) == length(accepted) do
      winners
    else
      keys = MapSet.new(winners, &key/1)
      by_winner = Enum.group_by(requests, &carrier(&1, keys, winners), & &1.coverage)
      Enum.map(winners, &attach(&1, by_winner))
    end
  end

  defp key(result), do: {result.byte_start, result.byte_end, result.entity}

  defp carrier(parent, keys, winners) do
    if MapSet.member?(keys, key(parent)) do
      key(parent)
    else
      # A second conflict may have removed the overlapping winner as
      # well. Keep the offset-only request on a surviving result.
      winners |> Enum.find(hd(winners), &Obscura.Conflict.overlaps?(parent, &1)) |> key()
    end
  end

  defp attach(result, by_winner) do
    case Map.fetch(by_winner, key(result)) do
      {:ok, lists} -> %{result | coverage: union(Enum.concat(lists))}
      :error -> result
    end
  end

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
