defmodule Obscura.Recognizer.AttributionTest do
  use ExUnit.Case, async: true

  alias Obscura.Recognizer.NER.FakeServing

  @companies [
    "North Ridge Bank",
    "ATLAS BANK",
    "Cedar Grove Logistics",
    "Acme Health Inc",
    "Harbor Point University",
    "Silver Lake Insurance",
    "Evergreen Consulting",
    "Northern Star Capital Partners",
    "West End Research, LLC"
  ]

  test "a company after by does not trigger a person-only redaction" do
    for company <- @companies do
      text = "The report was prepared by #{company}."
      assert {:ok, []} = Obscura.analyze(text, profile: :fast, entities: [:person])
      assert {:ok, %{text: ^text}} = Obscura.redact(text, profile: :fast, entities: [:person])

      assert {:ok, [%{entity: :organization, text: ^company}]} =
               Obscura.analyze(text, profile: :fast, entities: [:organization])

      assert {:ok, %{text: "The report was prepared by [REDACTED]."}} =
               Obscura.redact(text, profile: :fast)
    end
  end

  test "a company in one attribution does not suppress other authors or change byte offsets" do
    text = "Résumé by Maya Patel, sponsored by North Ridge Bank and edited by Anne-Marie O'Neil."

    assert {:ok, [first, last]} =
             Obscura.analyze(text, profile: :fast, entities: [:person], include_text: false)

    for {result, name} <- [{first, "Maya Patel"}, {last, "Anne-Marie O'Neil"}] do
      assert result.metadata.pattern == :by_person
      assert result.text == nil
      assert {result.byte_start, result.byte_end - result.byte_start} == :binary.match(text, name)
    end

    assert {:ok, redacted} =
             Obscura.redact(text,
               profile: :fast,
               operators: %{
                 person: %{type: :replace, value: "[P]"},
                 organization: %{type: :replace, value: "[O]"}
               }
             )

    assert redacted.text == "Résumé by [P], sponsored by [O] and edited by [P]."
  end

  test "suffix checks respect token boundaries, punctuation and credentials" do
    for name <- ["Jordan Banks", "Maya Banker", "João Mendes", "Ana María Cruz MD", "Chris Mills"] do
      assert {:ok, [%{entity: :person, text: ^name}]} =
               Obscura.analyze("Signed by #{name}.", profile: :fast)
    end
  end

  test "a surname prefix, credential or lowercase description is not a company suffix" do
    for {text, name} <- [
          {"Filed by Alex Bank-Smith.", "Alex Bank-Smith"},
          {"Filed by Riley Bank MD.", "Riley Bank MD"},
          {"Filed by Maya Patel, company spokesperson.", "Maya Patel"}
        ] do
      assert {:ok, [%{entity: :person, text: ^name}]} = Obscura.analyze(text, profile: :fast)
    end
  end

  test "profiles without organization support keep their explicit error" do
    opts = [profile: :regex_only, entities: [:organization], recognizers: [:default]]

    assert {:error, {:unsupported_entities, [:organization]}} =
             Obscura.analyze("by Atlas Bank", opts)

    assert {:error, {:unsupported_entities, [:organization]}} =
             Obscura.analyze_many(["by Atlas Bank"], opts)
  end

  test "hybrid profiles respect person-only scope without relying on model predictions" do
    serving = FakeServing.new([])
    texts = ["Filed by Silver Lake Insurance.", "Filed by Maya Patel."]

    for opts <- [
          [profile: :balanced, serving: serving],
          [profile: :accurate, servings: %{primary: serving, location: serving}]
        ] do
      assert {:ok, [[], [%{entity: :person, text: "Maya Patel"}]]} =
               Obscura.analyze_many(texts, [entities: [:person]] ++ opts)

      assert {:ok, [[%{entity: :organization}], [%{entity: :person}]]} =
               Obscura.analyze_many(texts, opts)
    end
  end
end
