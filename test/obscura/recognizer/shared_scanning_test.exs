defmodule Obscura.Recognizer.SharedScanningTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.Address
  alias Obscura.Recognizer.Cues
  alias Obscura.Recognizer.IPAddress
  alias Obscura.Recognizer.Location
  alias Obscura.Recognizer.Postal

  @opts [profile: :deterministic_plus, requested_profile: :fast, explain: true]

  property "overlapping cues select the same rules as independent searches, in rule order" do
    check all(
            parts <-
              list_of(member_of(["abc", "bc", "b", "a", "💡", " ", "xy", "x"]), max_length: 50)
          ) do
      text = Enum.join(parts)
      words = ["bc", "abc", "ab", "b", "x", "xy", "abc", "💡"]
      rules = for word <- words, do: {word, word}
      found = Cues.select(__MODULE__, text, Cues.literals([rules]))
      expected = Enum.filter(words, &String.contains?(text, &1))
      assert Cues.run(found, rules, &[&1]) == expected
    end
  end

  test "shared records retain only rule keys and flags for a cue-only document" do
    text = String.duplicate("ADDRESS: CITY COUNTRY BOX ZIP ", 500)
    records = Postal.records(text, @opts)
    assert %{inline: [], streets: [], places: [], cues: cues} = records
    assert Map.keys(records) |> Enum.sort() == [:cues, :inline, :places, :streets]
    assert %{"address" => true, "address:" => true, "country" => true, locality: true} = cues

    for {key, value} <- cues do
      assert value == true
      if is_binary(key), do: refute(ResultText.borrowed?(key))
    end
  end

  test "field and inline rules remain independent of the extended layout profile" do
    opts = Keyword.put(@opts, :requested_profile, :spacy_cpu)

    for key <- ["BIRTHPLACE", "Country", "Deſtination"] do
      text = "Ref: 42; " <> key <> "=Lima"

      assert [%{text: "Lima", metadata: %{pattern: :location_field}}] =
               Location.analyze(text, opts)
    end

    text = "🏡 Addreſſ: 23 Elm Road, Zürich"

    assert [%{text: "Zürich", metadata: %{pattern: :inline_address_city}}] =
             Location.analyze(text, opts)
  end

  test "numbered layouts accept non-LF line breaks" do
    for separator <- ["\r", "\u0085", "\u2028", "\u2029"] do
      text = "43 Maple Lane" <> separator <> "Portland, OR 97201"
      assert Enum.any?(Location.analyze(text, @opts), &(&1.text == "Portland"))
    end
  end

  test "multiple locations keep the original pattern order and repeated matches" do
    input = "Where: Lima. We moved here from London. Where: Oslo. She returned to Paris by train."
    results = Location.analyze(input, @opts)

    assert Enum.map(results, &{&1.metadata.pattern, &1.text}) == [
             {:travel_destination, "Paris"},
             {:where_location, "Lima"},
             {:where_location, "Oslo"},
             {:moved_from, "London"}
           ]
  end

  test "case folding never changes source bytes or makes case-sensitive rules match" do
    prefix = "街 🏠 José LiVeſ AT 42 "
    input = prefix <> "Elm Road, Zürich"

    assert Enum.any?(Address.analyze(input, @opts), fn span ->
             span.metadata.pattern == :lives_at_address and span.text == "Elm Road" and
               span.byte_start == byte_size(prefix)
           end)

    assert Enum.any?(Location.analyze(input, @opts), &(&1.text == "Zürich"))
    assert [] == Location.analyze("where: Lima", @opts)
    assert [] == Address.analyze("zip: 90210", @opts)
  end

  test "unlabeled layouts and multiline postal fields still run without word cues" do
    text = "23 Elm Road\nSuite 4\nParis\nFrance 12345"

    assert Enum.any?(
             Address.analyze(text, @opts),
             &(&1.metadata.pattern == :standalone_postal_block)
           )

    assert Enum.map(Location.analyze(text, @opts), & &1.text) == ["Paris", "France"]
  end

  test "IPv6 gates accept compressed and full addresses and keep IPv4 first" do
    for ip <- ["::", "::1", "2001:db8::", "2001:DB8:abcd:1234:0:0:0:1", "fe80::1"] do
      input = "💡 [" <> ip <> "] 192.0.2.1"
      assert [v4, v6] = IPAddress.analyze(input, @opts)
      assert {v4.text, v4.explanation.pattern} == {"192.0.2.1", :ipv4}
      assert {v6.text, v6.explanation.pattern} == {ip, :ipv6}
      assert v6.byte_start == byte_size("💡 [")
    end

    for text <- ["", ".", "..", "1.2.", "09:30", "a:b", "x:x invalid 1.2.3.999"] do
      assert [] == IPAddress.analyze(text, @opts)
    end
  end
end
