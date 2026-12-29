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

  test "an organization word within a name cannot claim a shorter prefix" do
    for name <- ["Alex Bank Smith", "Maya Bank O'Neil", "Marie Bank Évrard", "Jordan Bank-Smith"] do
      assert_person_byline(name, ".")
    end
  end

  test "generational suffixes and credentials keep the full byline with the person" do
    for name <- [
          "Riley Bank Jr",
          "James Bank III",
          "Jordan Bank PhD",
          "Alex Bank Smith Jr",
          "Riley Bank M.D",
          "Jordan Bank Ph.D"
        ] do
      assert_person_byline(name, ".")
    end
  end

  test "comma-separated credentials disambiguate the author without extending the name" do
    for suffix <- [", MD.", ", PhD.", ", Jr.", ", III.", ", RN.", ", Ph.D."] do
      assert_person_byline("Riley Bank", suffix)
    end
  end

  test "a job title after a comma stays outside the author and organization operators" do
    for title <- ["Company Secretary", "Company Director"] do
      assert_person_byline("Maya Patel", ", #{title}.")
    end

    assert_person_byline("Riley Bank", ", Company secretary.")

    text = "Report by Maya Patel, Company Secretary, sponsored by West End Research, LLC."

    operators = %{
      person: %{type: :replace, value: "[P]"},
      organization: %{type: :replace, value: "[O]"}
    }

    assert {:ok, %{text: "Report by [P], Company Secretary, sponsored by [O]."}} =
             Obscura.redact(text, profile: :fast, operators: operators)
  end

  test "the last suffix still identifies multi-word organizations" do
    for company <- [
          "North Ridge Bank Group",
          "Acme Research Company",
          "Atlas Bank, Ltd",
          "West Company Group",
          "Atlas Limited Bank"
        ] do
      text = "Sponsored by #{company} today."

      assert {:ok, [%{entity: :organization, text: ^company}]} =
               Obscura.analyze(text, profile: :fast)

      assert {:ok, []} = Obscura.analyze(text, profile: :fast, entities: [:person])
    end
  end

  test "an executive title after an organization preserves its full name" do
    for company <- ["West End Research, LLC", "North Ridge Bank", "Acme Inc"] do
      text = "Presented by #{company} CEO."

      assert {:ok, [%{entity: :organization, text: ^company}]} =
               Obscura.analyze(text, profile: :fast)

      assert {:ok, %{text: "Presented by [REDACTED] CEO."}} =
               Obscura.redact(text, profile: :fast)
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

  defp assert_person_byline(name, tail) do
    text = "Résumé by " <> name <> tail
    masked = "Résumé by [REDACTED]" <> tail
    assert {:ok, []} = Obscura.analyze(text, profile: :fast, entities: [:organization])

    for opts <- [[profile: :fast], [profile: :fast, entities: [:person]]] do
      assert {:ok, [%{entity: :person, text: ^name} = span]} = Obscura.analyze(text, opts)
      assert span.metadata.pattern == :by_person
      assert {span.byte_start, span.byte_end - span.byte_start} == :binary.match(text, name)
      assert {:ok, %{text: ^masked}} = Obscura.redact(text, opts)
    end
  end
end
