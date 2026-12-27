defmodule Obscura.Context.Window do
  @moduledoc """
  Byte-window helpers for context enhancement.
  """

  # Dense records can require context on many detections. Index the
  # tokenizer output once, then copy only the two small windows per span.
  @doc false
  def index(artifacts) do
    {List.to_tuple(artifacts.token_offsets), List.to_tuple(artifacts.normalized_tokens)}
  end

  @doc false
  def groups({offsets, tokens}, first, last, before, after_count) do
    size = tuple_size(offsets)
    left = lower_bound(offsets, :byte_end, first + 1, 0, size)
    right = lower_bound(offsets, :byte_start, last, left, size)

    [
      terms(tokens, max(0, left - before), left),
      terms(tokens, right, min(size, right + after_count))
    ]
  end

  defp terms(tokens, first, last) do
    for i <- first..(last - 1)//1, do: elem(tokens, i)
  end

  defp lower_bound(_, _, _, lo, lo), do: lo

  defp lower_bound(offsets, key, target, lo, hi) do
    mid = div(lo + hi, 2)

    if Map.fetch!(elem(offsets, mid), key) < target do
      lower_bound(offsets, key, target, mid + 1, hi)
    else
      lower_bound(offsets, key, target, lo, mid)
    end
  end

  @doc """
  Returns nearby text around a byte span.
  """
  @spec around(String.t(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: String.t()
  def around(text, start, end_offset, window)
      when is_binary(text) and is_integer(start) and is_integer(end_offset) and is_integer(window) do
    left = max(start - window, 0)
    right = min(end_offset + window, byte_size(text))
    byte_length = right - left

    binary_part(text, left, byte_length)
  rescue
    ArgumentError -> ""
  end
end
