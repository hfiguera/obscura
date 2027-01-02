defmodule Obscura.Recognizer.GLiNER.UrchadeRealModelTest do
  use ExUnit.Case, async: false

  alias Obscura.Eval.PresidioCompatibility
  alias Obscura.Recognizer.GLiNER
  alias Obscura.Recognizer.GLiNER.Ortex

  @moduletag :experimental
  @moduletag :gliner_urchade

  test "Urchade reports the loaded full model when the requested variant is unavailable" do
    assert {:ok, report} =
             PresidioCompatibility.run(
               profile: :hybrid_gliner_urchade,
               dataset: :generated_small,
               limit: 5,
               gliner_ortex: true,
               onnx_variant: :quantized,
               model_dir: System.fetch_env!("OBSCURA_GLINER_URCHADE_MODEL_DIR")
             )

    assert report.dataset.sample_count == 5
    assert report.runtime_backend.adapter == :ortex
    assert report.model.alias == :urchade_gliner_multi_pii_v1
    assert report.gliner.onnx_variant == :full
    assert report.gliner.per_label_thresholds["organization"] == 0.9
  end

  test "Urchade GLiNER runs through Ortex with exact byte offsets" do
    model_dir = System.fetch_env!("OBSCURA_GLINER_URCHADE_MODEL_DIR")

    assert {:ok, serving} =
             Ortex.build(model: :urchade_gliner_multi_pii_v1, model_dir: model_dir)

    text = "José Álvarez joined Acme GmbH in München."
    assert {:ok, spans} = Ortex.run(serving, text)

    assert {:ok, results} = GLiNER.analyze(text, serving: serving)

    assert {:ok, [^results, ^results]} =
             GLiNER.analyze_many([text, text], adapter: :ortex, serving: serving)

    assert Enum.map(results, & &1.text) == Enum.map(spans, & &1.text)

    assert Enum.any?(spans, fn span ->
             span.entity == :person and span.byte_start == 0 and span.byte_end == 14
           end)

    assert Enum.all?(spans, fn span ->
             binary_part(text, span.byte_start, span.byte_end - span.byte_start) == span.text
           end)
  end
end
