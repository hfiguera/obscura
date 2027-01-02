Code.require_file(
  "../../../../eval/gliner/native_spikes/native.exs",
  __DIR__
)

defmodule Obscura.Recognizer.GLiNER.NativeSpikesTest do
  use ExUnit.Case, async: false

  alias Obscura.Eval.GLiNER.NativeSpikes

  @moduletag :experimental
  @moduletag :gliner_spikes
  @tolerance 5.0e-5

  setup_all do
    {:ok, _applications} = Application.ensure_all_started(:emlx)

    directory = System.get_env("OBSCURA_GLINER_NATIVE_SPIKE_DIR", ".cache/gliner-native-spikes")
    tensors = NativeSpikes.load!(directory)
    {:ok, tensors: tensors}
  end

  test "BiLSTM and markerV0 span head match the pinned Python oracle on EMLX GPU", %{
    tensors: tensors
  } do
    actual =
      run_gpu(
        &NativeSpikes.head/2,
        NativeSpikes.head_inputs(tensors),
        NativeSpikes.head_params(tensors)
      )

    assert_emlx!(actual)

    assert_parity!(
      actual,
      NativeSpikes.head_expected(tensors),
      NativeSpikes.head_names()
    )
  end

  test "mDeBERTa encoder block zero matches the pinned Python oracle on EMLX GPU", %{
    tensors: tensors
  } do
    actual =
      run_gpu(
        &NativeSpikes.block/2,
        NativeSpikes.block_inputs(tensors),
        NativeSpikes.block_params(tensors)
      )

    assert_emlx!(actual)

    assert_parity!(
      actual,
      NativeSpikes.block_expected(tensors),
      NativeSpikes.block_names()
    )
  end

  defp run_gpu(function, input, params) do
    compiled =
      Nx.Defn.jit(function,
        compiler: EMLX,
        device: :gpu
      )

    compiled.(transfer(input), transfer(params))
  end

  defp transfer(container), do: Nx.backend_transfer(container, {EMLX.Backend, device: :gpu})

  defp assert_emlx!(result) do
    for tensor <- Tuple.to_list(result) do
      %{data: %{__struct__: EMLX.Backend, ref: {:gpu, _}}} = tensor
    end
  end

  defp assert_parity!(actual, expected, names) do
    for {stage, comparison} <- NativeSpikes.compare(actual, expected, names) do
      assert comparison.max_abs <= @tolerance,
             "#{stage} max abs error #{comparison.max_abs} exceeds #{@tolerance}"
    end
  end
end
