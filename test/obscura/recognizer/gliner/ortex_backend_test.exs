defmodule Obscura.Recognizer.GLiNER.OrtexBackendTest do
  use ExUnit.Case, async: true

  @moduletag :experimental
  @moduletag :gliner_ortex

  test "bounded reads count elements for token IDs, masks and logits" do
    for type <- [:s64, :u8, :f32] do
      host = Nx.tensor([[0, 1], [2, 3]], type: type, backend: Nx.BinaryBackend)
      tensor = Nx.backend_transfer(host, Ortex.Backend)

      for limit <- [0, 1, 3, 4, 5] do
        assert Nx.to_binary(tensor, limit: limit) == Nx.to_binary(host, limit: limit)
      end
    end
  end

  test "a copy survives release of the original native tensor" do
    tensor = Nx.tensor([[[1, 2], [3, 4]]], type: :s64, backend: Ortex.Backend)
    copy = Nx.backend_copy(tensor, Ortex.Backend)
    host = Nx.backend_copy(tensor, Nx.BinaryBackend)
    assert :ok = Nx.backend_deallocate(tensor)
    assert Nx.to_list(host) == [[[1, 2], [3, 4]]]

    result = copy |> Nx.squeeze(axes: [0]) |> Nx.reshape({4}) |> Nx.backend_transfer()
    assert Nx.to_list(result) == [1, 2, 3, 4]
    assert Nx.type(result) == {:s, 64}
  end

  test "FP8 tensors are rejected before reaching the unsupported native conversion" do
    tensor = Nx.from_binary(<<0x38>>, :f8_e4m3fn, backend: Nx.BinaryBackend)

    assert_raise ArgumentError, ~r/unsupported Ortex tensor type/, fn ->
      Nx.backend_transfer(tensor, Ortex.Backend)
    end
  end
end
