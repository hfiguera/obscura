defmodule Obscura.Tiktoken.BPETest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Tiktoken.BPE

  test "merges lowest-rank byte pairs until stable" do
    ranks = %{
      "a" => 0,
      "b" => 1,
      "c" => 2,
      "ab" => 3,
      "bc" => 4,
      "abc" => 5
    }

    assert {:ok, [5]} = BPE.encode_piece("abc", ranks)
  end

  test "keeps lower-priority alternatives split" do
    ranks = %{
      "a" => 0,
      "b" => 1,
      "c" => 2,
      "ab" => 3,
      "bc" => 4
    }

    assert {:ok, [3, 2]} = BPE.encode_piece("abc", ranks)
  end

  test "a middle merge invalidates both overlapping pairs and exposes new neighbors" do
    ranks = %{
      "a" => 0,
      "b" => 1,
      "c" => 2,
      "d" => 3,
      "bc" => 4,
      "ab" => 5,
      "cd" => 6,
      "abc" => 7,
      "bcd" => 8,
      "abcd" => 9
    }

    piece = :binary.copy("abcd", 40)
    assert BPE.encode_piece!(piece, ranks) == List.duplicate(9, 40)
    assert BPE.encode_piece!(piece, Map.delete(ranks, "abc")) == List.duplicate(9, 40)
  end

  test "equal ranks prefer the leftmost pair across the long-piece boundary" do
    ranks = %{"a" => 0, "b" => 1, "c" => 2, "ab" => 3, "bc" => 3}

    for n <- [99, 100, 101] do
      piece = :binary.copy("abc", 33) <> :binary.copy("c", n - 99)
      expected = List.flatten(List.duplicate([3, 2], 33)) ++ List.duplicate(2, n - 99)
      assert BPE.encode_piece!(piece, ranks) == expected
    end
  end

  test "empty, exact and unknown pieces preserve the public result and error contracts" do
    piece = :binary.copy(<<255>>, 101)
    assert {:ok, []} = BPE.encode_piece("", %{})
    assert {:ok, [123]} = BPE.encode_piece(piece, %{piece => 123})

    for unknown <- [<<255>>, piece] do
      assert {:error, :unknown_bpe_piece} = BPE.encode_piece(unknown, %{})
      assert_raise ArgumentError, fn -> BPE.encode_piece!(unknown, %{}) end
    end
  end

  property "long binary pieces agree with an independent left-to-right merge scan" do
    alphabet = [<<0>>, <<195>>, <<169>>, <<255>>]
    pairs = for a <- alphabet, b <- alphabet, do: a <> b
    triples = for pair <- pairs, a <- alphabet, do: pair <> a

    check all(
            bytes <- list_of(member_of(alphabet), min_length: 100, max_length: 160),
            merges <- uniq_list_of(member_of(pairs ++ triples), min_length: 12, max_length: 32),
            max_runs: 40
          ) do
      ranks = Map.new(Enum.with_index(alphabet ++ merges))
      assert BPE.encode_piece!(IO.iodata_to_binary(bytes), ranks) == scan(bytes, ranks)
    end
  end

  defp scan(tokens, ranks) do
    best =
      tokens
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.with_index()
      |> Enum.flat_map(fn {[left, right], index} ->
        case Map.fetch(ranks, left <> right) do
          {:ok, rank} -> [{rank, index}]
          :error -> []
        end
      end)
      |> Enum.min(fn -> nil end)

    case best do
      nil ->
        Enum.map(tokens, &Map.fetch!(ranks, &1))

      {_, index} ->
        {prefix, [left, right | rest]} = Enum.split(tokens, index)
        scan(prefix ++ [left <> right | rest], ranks)
    end
  end
end
