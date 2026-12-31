defmodule Obscura.Recognizer.PostalLayoutTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Analyzer.Result
  alias Obscura.Recognizer.Location
  alias Obscura.Recognizer.Postal
  alias Obscura.Recognizer.Postal.Layout

  @opts [profile: :fast, entities: [:location, :street_address], telemetry: false]

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, _) do
      send(self(), {:read, value})
      {:ok, "[PLACE]"}
    end
  end

  property "component offsets stay exact across line endings and horizontal whitespace" do
    check all(
            sep <- member_of([", ", "\n", "\r\n  "]),
            space <- member_of([" ", "   ", "\t", "\u00A0"]),
            {city, region, code} <-
              member_of([{"Fort Collins", "CO", "80521-1234"}, {"Montréal", "QC", "H2X 1Y4"}])
          ) do
      street = "24 Église Street"
      text = "📫 " <> street <> sep <> "Suite 3" <> sep <> city <> ", " <> region <> space <> code
      assert {:ok, spans} = Obscura.analyze(text, @opts)
      assert Enum.map(spans, & &1.text) == [street, "Suite 3", city, region, code]

      for span <- spans do
        assert binary_part(text, span.byte_start, span.byte_end - span.byte_start) == span.text
      end

      assert {:ok, [^spans]} = Obscura.analyze_many([text], @opts)
    end
  end

  test "postcodes before and after cities remain independent of location readers" do
    for {tail, city, code} <- [
          {"10115 Berlin", "Berlin", "10115"},
          {"London SW1A 2AA", "London", "SW1A 2AA"},
          {"Vancouver, BC V3A 1K9", "Vancouver", "V3A 1K9"}
        ] do
      text = "56 Park Avenue, " <> tail <> " | Access code: 12345"
      opts = Keyword.put(@opts, :operators, %{location: %{type: :custom, module: Reader}})
      assert {:ok, result} = Obscura.redact(text, opts)
      refute result.text =~ code
      assert result.text =~ "Access code: 12345"
      assert_received {:read, ^city}
      if city == "Vancouver", do: assert_received({:read, "BC"})
      refute_received {:read, _}
    end
  end

  test "bounded keys work independently with explicit entity filtering" do
    text = "City: São Paulo | Country：Brasil; Postal Code=01310\r\nDestination: 東京"
    assert {:ok, places} = Obscura.analyze(text, profile: :fast, entities: [:location])
    assert Enum.map(places, & &1.text) == ["São Paulo", "Brasil", "東京"]

    assert {:ok, [%{text: "01310"}]} =
             Obscura.analyze(text, profile: :fast, entities: [:street_address])

    assert {:ok, hidden} = Obscura.analyze(text, [include_text: false] ++ @opts)
    assert [_, _, _, _] = hidden
    assert Enum.all?(hidden, &is_nil(&1.text))

    assert [] ==
             Location.analyze("City: Boston",
               profile: :deterministic_plus,
               requested_profile: :spacy_cpu
             )
  end

  test "a sentence stop is outside a city and unverified continuations cannot open a field" do
    assert {:ok, [%{text: "Brighton"}]} =
             Obscura.analyze("52 Elm Road, Brighton.", profile: :fast, entities: [:location])

    for text <- [
          "City: Unknown",
          "City: Omaha Access Code",
          "State: pending",
          "Order: 12 Main St, London",
          "City: Alice PIN: 2011",
          "City: Bob@example.org",
          "Next City: Lima",
          "City: A123",
          "23 Maple Road\nJane Smith",
          "Account: 10115",
          "Postal code: 12345-X",
          "Avenue: A, Paris"
        ] do
      assert %{streets: [], places: []} = Postal.records(text, profile: :deterministic_plus)
    end
  end

  test "Efficient keeps the model span exact and protects only strongly supported adjacent bytes" do
    prefix = String.duplicate("📮", 45) <> " "
    text = prefix <> "42 Orchard Mews, Toronto, ON M5V 2T6 | PIN: 34721"
    model = prediction(text, "Toronto")
    protected = Layout.protect(model, text)
    assert %{protected | coverage: []} == model
    assert [_, _] = protected.coverage
    opts = [operators: %{location: %{type: :custom, module: Reader}}]
    assert {:ok, result} = Obscura.anonymize(text, [protected], opts)
    assert_received {:read, "Toronto"}
    refute_received {:read, _}
    refute result.text =~ "Orchard"
    refute result.text =~ "M5V"
    assert String.starts_with?(result.text, prefix)
    assert String.ends_with?(result.text, " | PIN: 34721")
  end

  test "a model street anchor can protect a house number but not an invoice or a bare city prefix" do
    text = "Meet at 14 Maple Grove"

    assert [%{byte_start: 8, byte_end: 11}] =
             Layout.protect(prediction(text, "Maple Grove"), text).coverage

    for {text, value} <- [
          {"Invoice: 14 Maple Grove", "Maple Grove"},
          {"Invoice: 14 Maple Grove, Athens", "Athens"},
          {"Code 90210 London", "London"},
          {"Chicago, IL 12345X", "Chicago"},
          {"Athens, ID: 12345", "Athens"}
        ] do
      anchor = prediction(text, value)
      assert Layout.protect(anchor, text) == anchor
    end
  end

  test "greetings, instructions and contact names after a street cannot become a locality" do
    for tail <- ["Thanks", "Dr. Casey", "Please", "Leave At Door", "Attention", "Regards"] do
      text = "34 Valley Road, " <> tail

      assert {:ok, [%{entity: :street_address, text: "34 Valley Road"}]} =
               Obscura.analyze(text, @opts)

      opts = Keyword.put(@opts, :operators, %{location: %{type: :custom, module: Reader}})
      assert {:ok, result} = Obscura.redact(text, opts)
      assert String.ends_with?(result.text, ", " <> tail)
      refute_received {:read, _}
    end
  end

  test "discard placeholder values and operational states while keeping explicit city fields" do
    for text <- [
          "City: Not Provided",
          "County: See Above",
          "Destination: TBD",
          "State: Active",
          "State: Disabled",
          "Location: Offline",
          "Location: Remote"
        ] do
      assert {:ok, []} = Obscura.analyze(text, @opts)
    end

    assert {:ok, [%{text: "Remote"}, %{text: "Oregon"}]} =
             Obscura.analyze("City: Remote; State: Oregon", @opts)

    # A matching postcode is stronger evidence than the title-like prefix.
    assert {:ok, [%{text: "Dr. Phillips"}, %{text: "FL"}]} =
             Obscura.analyze("87 Lake Road, Dr. Phillips, FL 32819",
               profile: :fast,
               entities: [:location]
             )
  end

  test "folded cues only gate scans and never define the source byte offsets" do
    text = "📮 ſ | ſTATE：Québec; POSTAL CODE=H2X 1Y4\nP.O. BOX 78\nZip Code: 02109"
    assert {:ok, results} = Obscura.analyze(text, @opts)
    assert Enum.map(results, & &1.text) == ["Québec", "H2X 1Y4", "P.O. BOX 78", "02109"]

    assert {:ok, [^results, [], ^results]} =
             Obscura.analyze_many([text, "ordinary prose", text], @opts)
  end

  test "line break and house gates accept Unicode and do not depend on ASCII commas" do
    for br <- ["\r", "\r\n", "\u2028", "\u2029"] do
      text = "81 Église Street" <> br <> "10115 Berlin"
      assert {:ok, results} = Obscura.analyze(text, @opts)
      assert Enum.map(results, & &1.text) == ["81 Église Street", "10115", "Berlin"]
    end
  end

  test "Efficient gates admit compact postcodes, no gap, maximum gap and multibyte spaces" do
    for left <- ["42 Quarry Grove,", "42 Quarry Grove,    ", "42 Quarry Grove, 10115 "],
        right <- [" M5V2T6", "\u00A0M5V2T6", ",ON M5V 2T6"] do
      text = left <> "Toronto" <> right
      first = byte_size(left)
      stop = first + byte_size("Toronto")
      size = byte_size(text)

      assert [%{byte_start: ^stop, byte_end: ^size}, %{byte_start: 0, byte_end: ^first}] =
               Layout.protect(prediction(text, "Toronto"), text).coverage
    end
  end

  defp prediction(text, value) do
    {first, size} = :binary.match(text, value)

    %Result{
      start: first,
      end: first + size,
      byte_start: first,
      byte_end: first + size,
      score: 0.85,
      entity: :location,
      recognizer: :ner,
      text: value
    }
  end
end
