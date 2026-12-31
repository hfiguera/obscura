defmodule Obscura.Recognizer.ScanReuseTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.Address
  alias Obscura.Recognizer.Location
  alias Obscura.Recognizer.PersonName.Context

  @unicode_index ~r/[\p{L}\p{M}\p{N}_]+(?:['’-][\p{L}\p{M}\p{N}_]+)*|:(?=\s*\\?["“])|,/u

  property "the ASCII index has the same absolute offsets as the Unicode grammar" do
    part =
      member_of([".", "abc", "A", "4", "-", "_", "'", "*", ",", "\r\n", ": ", "\\", "\"", " "])

    check all(parts <- list_of(part, max_length: 80)) do
      text = Enum.join(parts)
      {words, _} = Context.windows(text)
      assert Tuple.to_list(words) == Regex.scan(@unicode_index, text, return: :index)
    end
  end

  test "indexed words retain dotted initials, whitespace, quotes and possessive boundaries" do
    for {text, name} <- [
          {"My name is Ava J. Bell.", "Ava J. Bell"},
          {"My name is Éva J.\u00A0Bell.", "Éva J.\u00A0Bell"},
          {"Jo: \\\"Hello!\"", "Jo"},
          {"Zoë: “Hello!”", "Zoë"},
          {"Álvaro’s sister arrived.", "Álvaro"},
          {"Full Name: **Jean-Luc O’Neil**", "Jean-Luc O’Neil"}
        ] do
      assert {:ok, [span]} = Obscura.analyze(text, profile: :fast, entities: [:person])
      assert span.text == name
      assert {span.byte_start, span.byte_end - span.byte_start} == :binary.match(text, name)
    end
  end

  test "a shared record has the same ownership and coverage as independent postal scans" do
    texts = [
      "Please deliver to this address: 42 Oak Street, Denver\rUSA",
      "Where: Lisbon",
      "Address: 15 Rue de la Paix, Paris\rFrance",
      "No locality here",
      "Address: 12 Maple Drive, Boise, ID 83702",
      "Please deliver to this address: 42 Oak Street, Denver\rUSA"
    ]

    for modules <- [[Address, Location], [Location, Address]], include_text <- [true, false] do
      opts = [
        profile: :fast,
        entities: Enum.map(modules, & &1.entity()),
        include_text: include_text,
        explain: true
      ]

      # Explicitly configured recognizers use their standalone entry points.
      independent = [built_ins: false, recognizers: Enum.map(modules, &{&1, []})] ++ opts

      expected =
        for text <- texts do
          assert {:ok, results} = Obscura.analyze(text, independent)
          results
        end

      assert Enum.any?(List.flatten(expected), &(&1.metadata.pattern == :inline_address_city))
      assert Enum.any?(List.flatten(expected), &(&1.coverage != []))

      for parallel <- [false, true] do
        shared = [parallel_recognizers: parallel] ++ opts
        assert {:ok, ^expected} = Obscura.analyze_many(texts, shared)

        for {text, results} <- Enum.zip(texts, expected) do
          assert {:ok, ^results} = Obscura.analyze(text, shared)
        end
      end
    end
  end
end
