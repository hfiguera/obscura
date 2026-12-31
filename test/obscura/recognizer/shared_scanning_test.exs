defmodule Obscura.Recognizer.SharedScanningTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.Address
  alias Obscura.Recognizer.Cues
  alias Obscura.Recognizer.IPAddress
  alias Obscura.Recognizer.Location

  @opts [profile: :deterministic_plus, requested_profile: :fast, explain: true]

  property "overlapping cues select the same rules as independent searches, in rule order" do
    check all(
            parts <-
              list_of(member_of(["abc", "bc", "b", "a", "💡", " ", "xy", "x"]), max_length: 50)
          ) do
      text = Enum.join(parts)
      words = ["bc", "abc", "ab", "b", "x", "xy", "abc", "💡"]
      rules = for word <- words, do: {word, fn -> [word] end}
      expected = Enum.filter(words, &String.contains?(text, &1))
      assert Cues.run(__MODULE__, text, rules) == expected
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
