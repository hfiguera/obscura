defmodule Obscura.PrivacyFilter.RealModelTest do
  use ExUnit.Case, async: false

  alias Obscura.Eval.ModelSuites
  alias Obscura.Recognizer.PrivacyFilter.Native
  alias Obscura.Vault.Memory

  @reference "eval/privacy_filter/fixtures/python_original_runtime_reference.json"
  @text "Ada Lovelace can be reached at ada@example.com or 415-555-0199."
  @person {:person, "Ada Lovelace", 0, 12}
  @email_phone [{:email, "ada@example.com", 31, 46}, {:phone, "415-555-0199", 50, 62}]
  @contacts [@person | @email_phone]
  @split_contacts [{:person, "Ada", 0, 3}, {:person, "Lovelace", 4, 12} | @email_phone]
  @redacted "[REDACTED] can be reached at [REDACTED] or [REDACTED]."

  @tag :experimental
  @tag :privacy_filter
  @tag timeout: 900_000
  test "native privacy-filter checkpoint runs through analyze, redaction, and vault flow" do
    checkpoint = ModelSuites.checkpoint!(:privacy_filter, System.get_env())

    assert {:ok, serving} =
             Native.new(
               checkpoint: checkpoint,
               backend: ModelSuites.privacy_backend!(:privacy_filter, System.get_env()),
               n_ctx: 128,
               decoder: :viterbi,
               trim_span_whitespace: true,
               discard_overlapping_spans: true
             )

    # OpenMed labels first and last names separately. Both map to :person.
    classes = serving.config.ner_class_names

    if "B-first_name" in classes and "B-last_name" in classes do
      assert_flow(serving, @split_contacts, "[REDACTED] " <> @redacted)
    else
      assert_flow(serving, @contacts, @redacted)
    end
  end

  test "recorded model logits protect all three contacts and preserve surrounding text" do
    assert_flow(replay!(@text), @contacts, @redacted)
  end

  test "empty model predictions leave the email and phone untouched even in the vault flow" do
    assert_flow(replay!(""), [], @text)
  end

  test "a person-only prediction cannot receive credit for built-in email or phone matches" do
    assert_flow(
      replay!("Ada Lovelace"),
      [@person],
      "[REDACTED] can be reached at ada@example.com or 415-555-0199."
    )
  end

  defp assert_flow(serving, expected, expected_text) do
    opts = [
      built_ins: false,
      recognizers: [{Native, serving: serving}],
      entities: Native.supported_entities()
    ]

    assert {:ok, results} = Obscura.analyze(@text, opts)
    assert Enum.map(results, &{&1.entity, &1.text, &1.byte_start, &1.byte_end}) == expected
    assert Enum.all?(results, &(&1.recognizer == :privacy_filter_native))

    replace = [operators: %{default: %{type: :replace, value: "[REDACTED]"}}] ++ opts
    assert {:ok, %{text: ^expected_text}} = Obscura.redact(@text, replace)

    vault = start_supervised!(Memory)
    reversible = [operators: %{default: %{type: :pseudonymize}}, vault: vault] ++ opts
    assert {:ok, pseudonymized} = Obscura.redact(@text, reversible)

    assert Enum.map(pseudonymized.items, &{&1.entity, &1.source_byte_start, &1.source_byte_end}) ==
             Enum.map(expected, fn {entity, _, first, last} -> {entity, first, last} end)

    for {_, value, _, _} <- expected, do: refute(pseudonymized.text =~ value)
    assert {:ok, @text} = Obscura.rehydrate(pseudonymized.text, vault: vault)
  end

  defp replay!(prefix) do
    reference = @reference |> File.read!() |> Jason.decode!()
    assert reference["text"] == @text
    classes = reference["ner_class_names"]
    assert ["O" | _] = classes
    assert String.starts_with?(@text, prefix)
    [rows] = reference["logits"]

    # Replay the recorded logits through the prefix, then force background predictions.
    cutoff = String.length(prefix)
    outside = [10.0 | List.duplicate(-10.0, length(classes) - 1)]

    scores =
      Enum.zip_with(rows, reference["char_ends"], fn row, last ->
        if last <= cutoff, do: row, else: outside
      end)

    assert {:ok, serving} =
             Native.new(
               config: %{encoding: reference["encoding"], ner_class_names: classes},
               decoder: :viterbi,
               n_ctx: reference["n_ctx"],
               model_fun: fn token_ids, _mask ->
                 assert Nx.to_flat_list(token_ids) == reference["token_ids"]
                 Nx.tensor([scores])
               end
             )

    serving
  end
end
