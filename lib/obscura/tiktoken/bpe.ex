defmodule Obscura.Tiktoken.BPE do
  @moduledoc false

  @max_rank 4_294_967_295
  @long_piece_bytes 100

  @spec encode_piece(binary(), %{binary() => non_neg_integer()}) ::
          {:ok, [non_neg_integer()]} | {:error, term()}
  def encode_piece(<<>>, _ranks), do: {:ok, []}

  def encode_piece(piece, ranks) when is_binary(piece) and is_map(ranks) do
    case Map.fetch(ranks, piece) do
      {:ok, token} ->
        {:ok, [token]}

      :error ->
        encode_split_piece(piece, ranks)
    end
  end

  @spec encode_piece!(binary(), %{binary() => non_neg_integer()}) :: [non_neg_integer()]
  def encode_piece!(piece, ranks) do
    case encode_piece(piece, ranks) do
      {:ok, tokens} -> tokens
      {:error, _reason} -> raise ArgumentError, "failed to BPE encode piece"
    end
  end

  defp encode_split_piece(piece, ranks) do
    if byte_size(piece) < @long_piece_bytes do
      {:ok, piece |> merge_tokens(ranks) |> Enum.map(&Map.fetch!(ranks, &1))}
    else
      {:ok, encode_long_piece(piece, ranks)}
    end
  rescue
    KeyError -> {:error, :unknown_bpe_piece}
  end

  # Each live token starts at a byte offset. Its links point to the preceding
  # token and the exclusive end of this one. Merging changes only two neighbors.
  defp encode_long_piece(piece, ranks) do
    size = byte_size(piece)
    links = Map.new(0..(size - 1), fn i -> {i, {i - 1, i + 1}} end)

    queue =
      Enum.reduce(0..(size - 2), :gb_sets.empty(), fn i, queue ->
        enqueue(queue, piece, ranks, i, i + 1, i + 2)
      end)

    merge_pairs(queue, links, piece, ranks)
  end

  # The first token has no predecessor.
  defp enqueue(queue, _piece, _ranks, -1, _right, _stop), do: queue

  # Tuple order preserves the scan's lowest rank and leftmost tie break.
  defp enqueue(queue, piece, ranks, left, right, stop) do
    case Map.get(ranks, binary_part(piece, left, stop - left), @max_rank) do
      rank when rank < @max_rank -> :gb_sets.add({rank, left, right, stop}, queue)
      _ -> queue
    end
  end

  defp merge_pairs(queue, links, piece, ranks) do
    if :gb_sets.is_empty(queue) do
      collect_ranks(0, links, piece, ranks, [])
    else
      {{_rank, left, right, stop}, rest} = :gb_sets.take_smallest(queue)

      case links do
        %{^left => {prev, ^right}, ^right => {^left, ^stop}} ->
          links = links |> Map.delete(right) |> Map.put(left, {prev, stop})
          queue = enqueue(rest, piece, ranks, prev, left, stop)
          update_successor(queue, links, piece, ranks, left, stop)

        # Either token was absorbed or grew since this pair was queued.
        _ ->
          merge_pairs(rest, links, piece, ranks)
      end
    end
  end

  defp update_successor(queue, links, piece, ranks, left, stop) do
    case links do
      %{^stop => {_, next}} ->
        queue = enqueue(queue, piece, ranks, left, stop, next)
        merge_pairs(queue, Map.put(links, stop, {left, next}), piece, ranks)

      _ ->
        merge_pairs(queue, links, piece, ranks)
    end
  end

  defp collect_ranks(offset, _links, piece, _ranks, acc) when offset == byte_size(piece),
    do: Enum.reverse(acc)

  defp collect_ranks(offset, links, piece, ranks, acc) do
    {_, stop} = Map.fetch!(links, offset)
    rank = Map.fetch!(ranks, binary_part(piece, offset, stop - offset))
    collect_ranks(stop, links, piece, ranks, [rank | acc])
  end

  defp merge_tokens(piece, ranks) do
    piece
    |> byte_tokens()
    |> merge_token_list(ranks)
  end

  defp byte_tokens(piece) do
    for <<byte <- piece>>, do: <<byte>>
  end

  defp merge_token_list([_single] = tokens, _ranks), do: tokens

  defp merge_token_list(tokens, ranks) do
    case best_pair(tokens, ranks) do
      {@max_rank, nil} ->
        tokens

      {_rank, index} ->
        tokens
        |> merge_at(index)
        |> merge_token_list(ranks)
    end
  end

  defp best_pair(tokens, ranks) do
    tokens
    |> Enum.chunk_every(2, 1, :discard)
    |> Stream.with_index()
    |> Enum.reduce({@max_rank, nil}, fn {[left, right], index}, {best_rank, best_index} ->
      rank = Map.get(ranks, left <> right, @max_rank)
      if rank < best_rank, do: {rank, index}, else: {best_rank, best_index}
    end)
  end

  defp merge_at(tokens, index) do
    {prefix, [left, right | suffix]} = Enum.split(tokens, index)
    prefix ++ [left <> right | suffix]
  end
end
