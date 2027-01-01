defmodule Obscura.PrivacyFilter.RealModelTest do
  use ExUnit.Case, async: false

  alias Obscura.Eval.ModelSuites
  alias Obscura.Recognizer.PrivacyFilter.Native
  alias Obscura.Vault.Memory

  @moduletag :experimental
  @moduletag :privacy_filter
  @moduletag timeout: 900_000

  test "native privacy-filter checkpoint runs through analyze, redaction, and vault flow" do
    checkpoint = ModelSuites.checkpoint!(:privacy_filter, System.get_env())
    text = "Ada Lovelace can be reached at ada@example.com or 415-555-0199."

    assert {:ok, serving} =
             Native.new(
               checkpoint: checkpoint,
               backend: ModelSuites.privacy_backend!(:privacy_filter, System.get_env()),
               n_ctx: 128,
               decoder: :viterbi,
               trim_span_whitespace: true,
               discard_overlapping_spans: true
             )

    recognizers = [{Native, serving: serving}]
    entities = Native.supported_entities()

    assert {:ok, results} = Obscura.analyze(text, entities: entities, recognizers: recognizers)
    assert [_result | _rest] = results
    assert Enum.any?(results, &(&1.entity in [:person, :email, :phone]))

    assert {:ok, redacted} =
             Obscura.redact(text,
               entities: entities,
               recognizers: recognizers,
               operators: %{default: %{type: :replace, value: "[REDACTED]"}}
             )

    assert redacted.text != text

    assert {:ok, vault} = Memory.start_link()

    assert {:ok, pseudonymized} =
             Obscura.redact(text,
               entities: entities,
               recognizers: recognizers,
               operators: %{default: %{type: :pseudonymize}},
               vault: vault
             )

    assert pseudonymized.text != text
    assert {:ok, ^text} = Obscura.rehydrate(pseudonymized.text, vault: vault)
  end
end
