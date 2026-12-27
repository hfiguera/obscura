defmodule Obscura.Profile.HybridRulesTest do
  use ExUnit.Case, async: true

  alias Obscura.Recognizer.NER.FakeServing

  defp options(:balanced), do: [profile: :balanced, serving: FakeServing.new([])]

  defp options(:accurate) do
    [
      profile: :accurate,
      primary_serving: FakeServing.new([]),
      location_serving: FakeServing.new([])
    ]
  end

  test "hybrids use extended rules even when both models return no candidates" do
    cases = [
      {"Dr. Alice Smith", :title, "Dr."},
      {"Dr. Alice Smith", :person, "Alice Smith"},
      {"Where: Denver", :location, "Denver"},
      {"Call 33-12345678", :phone, "33-12345678"},
      {"Date: 2025-06-20", :date_time, "2025-06-20"},
      {"Address: 123 Oak Street", :street_address, "123 Oak Street"}
    ]

    for profile <- [:balanced, :accurate] do
      opts = options(profile)
      assert {:ok, batch} = Obscura.analyze_many(Enum.map(cases, &elem(&1, 0)), opts)

      for {{text, entity, value}, results} <- Enum.zip(cases, batch) do
        assert {:ok, ^results} = Obscura.analyze(text, opts)
        assert Enum.any?(results, &(&1.entity == entity and &1.text == value))
        assert {:ok, redacted} = Obscura.redact(text, opts)
        refute redacted.text =~ value
      end
    end
  end

  test "explicit entity scopes and allow lists apply to the extended rules" do
    text = "Dr. Alice Smith on 2025-06-20"

    for profile <- [:balanced, :accurate] do
      opts = options(profile) ++ [entities: [:date_time], include_text: false]
      assert {:ok, %{text: "Dr. Alice Smith on [REDACTED]"}} = Obscura.redact(text, opts)

      allowed = [%{entity: :date_time, values: ["2025-06-20"]}]

      assert {:ok, %{text: ^text, items: []}} =
               Obscura.redact(text, [allow_list: allowed] ++ opts)
    end
  end

  test "basic and historical profile defaults do not gain the extra rules" do
    for profile <- [
          :regex_only,
          :hybrid_ner_tner_high_recall,
          :hybrid_ner_tner_jean_location
        ] do
      assert {:ok, []} =
               Obscura.analyze("Dr. Alice Smith on 2025-06-20",
                 profile: profile,
                 entities: [:person, :date_time, :title]
               )
    end
  end

  test "a titled name stops before the email on the next line" do
    for profile <- [:balanced, :accurate], newline <- ["\n", "\r\n"] do
      prefix = "Dr. Elizabeth Anderson" <> newline
      text = prefix <> "Bob.Smith@acme.co"
      opts = options(profile)
      assert {:ok, results} = Obscura.analyze(text, opts)
      assert [%{text: "Elizabeth Anderson"}] = Enum.filter(results, &(&1.entity == :person))

      for {operators, expected} <- [
            {%{phone: %{type: :mask}}, "[REDACTED] [REDACTED]" <> newline <> "[REDACTED]"},
            {%{default: %{type: :redact}}, " " <> newline}
          ] do
        assert {:ok, %{text: ^expected, items: [_, _, email]}} =
                 Obscura.redact(text, [operators: operators] ++ opts)

        assert email.entity == :email

        assert {email.source_byte_start, email.source_byte_end} ==
                 {byte_size(prefix), byte_size(text)}
      end
    end
  end

  test "email masks cover the whole email after a titled or billing name" do
    email = "Bob.Smith@example.com"
    mask = String.duplicate("*", String.length(email))

    for profile <- [:balanced, :accurate],
        sep <- [" ", "\t", "\n", "\r\n"],
        {label, replacement} <- [
          {"Dr. ", "[REDACTED] [REDACTED]"},
          {"Billing address: ", "Billing address: [REDACTED]"}
        ] do
      prefix = label <> "Elizabeth Anderson" <> sep
      text = prefix <> email
      opts = [operators: %{email: %{type: :mask}}] ++ options(profile)
      expected = replacement <> sep <> mask

      assert {:ok, %{text: ^expected, items: items}} = Obscura.redact(text, opts)
      assert %{entity: :email, operator: :mask} = item = List.last(items)

      assert {item.source_byte_start, item.source_byte_end} ==
               {byte_size(prefix), byte_size(text)}

      assert {:ok, %{data: %{note: ^expected}}} = Obscura.redact(%{note: text}, opts)
    end
  end

  test "fast protects line-wrapped names without swallowing a following email or field" do
    for break <- ["\n", "\r\n"] do
      for {text, expected} <- [
            {"Dear Dr.#{break}Elizabeth Anderson,", "Dear [REDACTED]#{break}[REDACTED],"},
            {"Dear Dr. Elizabeth#{break}Anderson,", "Dear [REDACTED] [REDACTED],"},
            {"Dear Dr. Alice Mary#{break}Anderson,", "Dear [REDACTED] [REDACTED],"},
            {"Dr. Alice Mary#{break}Acme Industries",
             "[REDACTED] [REDACTED]#{break}Acme Industries"},
            {"Billing address: Mary#{break}Bob.Smith@example.com",
             "Billing address: [REDACTED]#{break}[EMAIL]"},
            {"Consulted Dr. Alice#{break}Smith yesterday.",
             "Consulted [REDACTED] [REDACTED] yesterday."},
            {"Dr. Alice#{break}Smith#{break}Bob.Smith@acme.co",
             "[REDACTED] [REDACTED]#{break}[EMAIL]"},
            {"Mr. Smith#{break}Buyer: pending", "[REDACTED] [REDACTED]#{break}Buyer: pending"}
          ] do
        assert {:ok, %{text: ^expected}} = Obscura.redact(text, profile: :fast)
      end
    end
  end

  test "anonymizing retained model results masks the whole name containing a domain" do
    for {text, first, last, expected} <- [
          {"John Paul Smith.Jr", 0, 18, "******************"},
          {"I spoke to Alice B.Smith at noon.", 11, 24, "I spoke to ************* at noon."}
        ] do
      serving = FakeServing.new([%{label: "PERSON", start: first, end: last, score: 0.99}])
      opts = [profile: :balanced, serving: serving, conflict_strategy: :none]
      assert {:ok, [%{entity: :person}, %{entity: :domain}] = spans} = Obscura.analyze(text, opts)

      for detections <- [spans, Enum.reverse(spans)] do
        assert {:ok, %{text: ^expected, items: [item]}} =
                 Obscura.anonymize(text, detections, operators: %{default: %{type: :mask}})

        assert {item.entity, item.source_byte_start, item.source_byte_end} ==
                 {:person, first, last}
      end
    end
  end

  test "an address containing a city can be redacted with overlap-preserving policies" do
    text = "Address: 123 Oak Street, Denver"

    for profile <- [:balanced, :accurate], strategy <- [:none, false, :presidio_like] do
      opts = [conflict_strategy: strategy] ++ options(profile)
      assert {:ok, %{text: "Address: [REDACTED]", items: [item]}} = Obscura.redact(text, opts)
      assert {item.source_byte_start, item.source_byte_end} == {9, byte_size(text)}
      assert {:ok, %{data: %{note: "Address: [REDACTED]"}}} = Obscura.redact(%{note: text}, opts)
    end
  end

  test "redaction keeps the model's tail when a structured identifier overlaps it" do
    text = "Alice alice@example.com here"
    serving = FakeServing.new([%{label: "PERSON", start: 0, end: 11, score: 0.99}])
    opts = [profile: :balanced, serving: serving, entities: [:person, :email]]
    assert {:ok, [%{entity: :email}]} = Obscura.analyze(text, opts)
    assert {:ok, %{text: "[REDACTED] here", items: [item]}} = Obscura.redact(text, opts)
    assert {item.source_byte_start, item.source_byte_end} == {0, 23}
    assert {:ok, %{data: %{note: "[REDACTED] here"}}} = Obscura.redact(%{note: text}, opts)

    for {operators, expected} <- [
          {%{phone: %{type: :mask}}, "[REDACTED] here"},
          {%{conflict_policy: :none}, "[REDACTED] here"},
          {%{default: %{type: :redact}}, " here"}
        ] do
      mixed_opts = [operators: operators] ++ opts
      assert {:ok, %{text: ^expected}} = Obscura.redact(text, mixed_opts)
      assert {:ok, %{data: %{note: ^expected}}} = Obscura.redact(%{note: text}, mixed_opts)
    end
  end
end
