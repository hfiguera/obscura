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
