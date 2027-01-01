defmodule Obscura.Recognizer.NER.RealModelTest do
  use ExUnit.Case, async: false

  alias Obscura.Eval.ModelSuites
  alias Obscura.Recognizer.NER
  alias Obscura.Recognizer.NER.Serving
  alias Obscura.Vault.Memory

  @moduletag :real_model
  @moduletag timeout: 300_000

  test "dslim bert base NER runs through Obscura analyze, redaction, and vault flow" do
    text = "Rachel works at Google in Paris."

    assert {:ok, serving} =
             Serving.build(
               model: :dslim_bert_base_ner,
               compile: [batch_size: 1, sequence_length: 32],
               real_model_backend: ModelSuites.ner_backend!(System.get_env()),
               offline: true
             )

    opts = [
      entities: [:person, :organization, :location],
      built_ins: false,
      recognizers: [{NER, serving: serving, label_map: serving.model_spec.label_map}],
      recognizer_timeout: 60_000
    ]

    assert {:ok, results} = Obscura.analyze(text, opts)

    assert Enum.map(results, &{&1.entity, &1.text}) == [
             {:person, "Rachel"},
             {:organization, "Google"},
             {:location, "Paris"}
           ]

    replace = [operators: %{default: %{type: :replace, value: "[REDACTED]"}}] ++ opts
    expected = "[REDACTED] works at [REDACTED] in [REDACTED]."
    assert {:ok, %{text: ^expected}} = Obscura.redact(text, replace)
    assert {:ok, %{data: %{message: ^expected}}} = Obscura.redact(%{message: text}, replace)

    assert {:ok, vault} = Memory.start_link()
    reversible = [operators: %{default: %{type: :pseudonymize}}, vault: vault] ++ opts
    assert {:ok, pseudonymized} = Obscura.redact(text, reversible)
    refute String.contains?(pseudonymized.text, ["Rachel", "Google", "Paris"])
    assert {:ok, ^text} = Obscura.rehydrate(pseudonymized.text, vault: vault)

    assert {:ok, [%{content: safe_content}], llm_vault} =
             Obscura.LLM.redact_messages(
               [%{role: "user", content: text}],
               [create_vault: true] ++ opts
             )

    refute String.contains?(safe_content, ["Rachel", "Google", "Paris"])
    assert {:ok, ^text} = Obscura.LLM.rehydrate_response(safe_content, vault: llm_vault)
  end
end
