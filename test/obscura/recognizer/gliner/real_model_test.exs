defmodule Obscura.Recognizer.GLiNER.RealModelTest do
  use ExUnit.Case, async: false

  alias Obscura.Recognizer.GLiNER
  alias Obscura.Recognizer.GLiNER.Ortex

  @moduletag :experimental
  @moduletag :gliner_knowledgator

  test "Knowledgator returns source-aligned spans that redact the intended fields" do
    model_dir = System.fetch_env!("OBSCURA_GLINER_MODEL_DIR")
    assert {:ok, serving} = Ortex.build(model_dir: model_dir)
    text = "Rachel works at Google in Paris."
    assert {:ok, results} = GLiNER.analyze(text, serving: serving)

    assert Enum.map(results, &{&1.entity, &1.text, &1.byte_start, &1.byte_end}) == [
             {:person, "Rachel", 0, 6},
             {:organization, "Google", 16, 22},
             {:location, "Paris", 26, 31}
           ]

    assert {:ok, redacted} =
             Obscura.anonymize(text, results,
               operators: %{default: %{type: :replace, value: "[REDACTED]"}}
             )

    assert redacted.text == "[REDACTED] works at [REDACTED] in [REDACTED]."
  end
end
