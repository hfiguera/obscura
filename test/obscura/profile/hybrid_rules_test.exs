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

  test "redaction keeps the model's tail when a structured identifier overlaps it" do
    text = "Alice alice@example.com here"
    serving = FakeServing.new([%{label: "PERSON", start: 0, end: 11, score: 0.99}])
    opts = [profile: :balanced, serving: serving, entities: [:person, :email]]
    assert {:ok, [%{entity: :email}]} = Obscura.analyze(text, opts)
    assert {:ok, %{text: "[REDACTED] here", items: [item]}} = Obscura.redact(text, opts)
    assert {item.source_byte_start, item.source_byte_end} == {0, 23}
    assert {:ok, %{data: %{note: "[REDACTED] here"}}} = Obscura.redact(%{note: text}, opts)
  end
end
