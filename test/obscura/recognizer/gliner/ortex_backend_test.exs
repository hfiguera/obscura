defmodule Obscura.Recognizer.GLiNER.OrtexBackendTest do
  use ExUnit.Case, async: true

  @moduletag :experimental
  @moduletag :gliner_ortex

  test "GLiNER token IDs and span masks round-trip through Ortex without truncation" do
    for {type, values} <- [s64: [[0, 256, 128_001]], u8: [[1, 0, 1]]] do
      host = Nx.tensor(values, type: type, backend: Nx.BinaryBackend)
      tensor = Nx.backend_transfer(host, Ortex.Backend)
      assert Nx.shape(tensor) == Nx.shape(host)
      assert Nx.type(tensor) == Nx.type(host)
      assert Nx.to_binary(tensor) == Nx.to_binary(host)
      assert Nx.to_list(Nx.backend_transfer(tensor, Nx.BinaryBackend)) == values
    end
  end

  test "the decoder can read the entire logits tensor in row-major order" do
    tensor = Nx.tensor([[[[-2.0, 0.5], [1.25, 3.0]]]], type: :f32, backend: Ortex.Backend)
    assert Nx.shape(tensor) == {1, 1, 2, 2}
    assert Nx.to_flat_list(tensor) == [-2.0, 0.5, 1.25, 3.0]
  end

  test "the token classifier can remove the batch axis and read the scores" do
    scores = [[-2.0, 0.5], [1.25, 3.0]]
    logits = Nx.tensor([scores], type: :f32, backend: Ortex.Backend)
    assert logits |> Nx.squeeze(axes: [0]) |> Nx.to_list() == scores
  end
end
