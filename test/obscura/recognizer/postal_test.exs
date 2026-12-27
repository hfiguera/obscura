defmodule Obscura.Recognizer.PostalTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Operator.Hash
  alias Obscura.Recognizer.Postal
  alias Obscura.Vault

  defmodule Probe do
    @behaviour Obscura.Operator.Custom
    @impl true
    def apply(value, _, _) do
      send(self(), {:location, value})
      {:ok, "[PLACE]"}
    end
  end

  setup do
    {:ok, vault} = Vault.Memory.start_link()
    {:ok, vault: vault}
  end

  property "a second name after a city never becomes a region in the street reader", ctx do
    check all(
            join <- member_of([", ", ",\n", ",\r\n  "]),
            city <- member_of(["Denver", "São Paulo", "St. Louis"]),
            name <- member_of(["Jane Stone", "Alex Flores", "María Díaz"]),
            ending <- member_of(["", " 12345", " 80203-1234"])
          ) do
      input = "Address: 42 Oak Street" <> join <> city <> ", " <> name <> ending
      assert_workflows(input, [name], entities: [:street_address])
      assert_protected(input, name, ctx)
    end
  end

  property "a malformed street retains coverage without granting a raw operator access", ctx do
    check all(
            separator <- member_of([" / ", " | ", " ; ", " @ ", " — "]),
            value <- integer(1000..9999),
            policy <- member_of([:prefer_longer, :prefer_higher_confidence, :presidio_like])
          ) do
      street = "42 Oak" <> separator <> Integer.to_string(value) <> " Street"
      input = "Address: " <> street
      assert_workflows(input, [street], entities: [:street_address], conflict_strategy: policy)
      assert_protected(input, street, ctx)
    end
  end

  test "ambiguous inline locality labels retain protection with only location selected" do
    for {tail, value} <- [
          {"Boise, ID 83702", "ID 83702"},
          {"Town: Boston", "Boston"},
          {"Ville: Paris", "Paris"}
        ] do
      input = "Address: 42 Oak Street, " <> tail
      assert_workflows(input, [value], entities: [:location])
      assert {:ok, %{text: ^input}} = Obscura.redact(input, profile: :fast, entities: [:email])
    end
  end

  test "a city that starts with a unit abbreviation can still reach the location reader", ctx do
    assert_location_only("Address: 42 Oak Street, Stevens Point", "Stevens Point", ctx,
      entities: [:location]
    )
  end

  test "a bare CR cannot terminate coverage of an inline or wrapped address" do
    assert_workflows("Address: 15 Rue de la Paix, Paris\rFrance", [
      "15",
      "Rue de la Paix",
      "Paris",
      "France"
    ])

    assert_workflows("Please deliver to this address: 42 Oak Street, Denver\rUSA", [
      "42",
      "Oak Street",
      "Denver",
      "USA"
    ])

    assert_workflows("Address: 15 Rue de la Paix, Paris\r  France\r", [
      "15",
      "Rue de la Paix",
      "Paris",
      "France"
    ])

    assert_workflows("Address: 42 Oak Street, Denver, 80203\rUSA", ["Denver", "80203", "USA"],
      entities: [:location]
    )

    for middle <- ["Building B, Unit 3B", "Building B\rWest Wing\rUnit 3B"] do
      text = "Address: 42 Oak Street\r" <> middle <> "\rBoston, MA 02108\rEnd"
      assert_workflows(text, ["Building B", "Unit 3B", "Boston, MA 02108"])
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert String.ends_with?(result.text, "\rEnd")
    end
  end

  property "locality filters keep ambiguous values covered without handing them to a reader" do
    check all(
            key <- member_of(["Town: ", "Ville: ", "Ort=", "Locality: "]),
            city <- member_of(["Montréal", "San José", "Boston"]),
            zip <- integer(10_000..99_999)
          ) do
      for tail <- [key <> city, "ID #{zip}"] do
        text = "Address: 42 Oak Street, " <> tail

        assert_workflows(text, [if(String.starts_with?(tail, key), do: city, else: tail)],
          entities: [:location]
        )

        ops = %{location: %{type: :custom, module: Probe}}

        assert {:ok, _} =
                 Obscura.redact(text, profile: :fast, entities: [:location], operators: ops)

        refute_received {:location, _}
      end
    end
  end

  property "postal evidence retains intervening cells across line endings" do
    check all(
            br <- member_of(["\r", "\n", "\r\n  "]),
            middle <-
              list_of(member_of(["Building B, East", "Wing A / Floor 4", "Annex #1"]),
                min_length: 1,
                max_length: 4
              ),
            unit <- integer(100..999)
          ) do
      cells = middle ++ ["Unit #{unit}", "Boston, MA 02108"]
      text = Enum.join(["Address: 42 Oak Street" | cells] ++ ["End"], br)
      assert_workflows(text, cells, entities: [:street_address])
      assert {:ok, out} = Obscura.redact(text, profile: :fast)
      assert String.ends_with?(out.text, "End")
    end
  end

  test "trailing blank lines never disable the inline coverage anchor" do
    for ending <- ["\n\n", "\r\n  ", "\r\n\r\n", "\n\t\n"] do
      assert_workflows("Address: 15 Rue de la Paix, Paris" <> ending, [
        "15",
        "Rue de la Paix",
        "Paris"
      ])

      assert_workflows("Please deliver to this address: 42 Oak Street, Denver" <> ending, [
        "42",
        "Oak Street",
        "Denver"
      ])
    end
  end

  test "an unknown building line does not hide the following unit and locality", ctx do
    text = "Address: 42 Oak Street\rBuilding B\rUnit 3B\rBoston, MA 02108\rEnd"
    values = ["Building B", "Unit 3B", "Boston, MA 02108"]
    assert_workflows(text, values)
    assert_workflows(text, values, entities: [:street_address])
    for value <- values, do: assert_protected(text, value, ctx)
    assert {:ok, out} = Obscura.redact(text, profile: :fast)
    assert String.ends_with?(out.text, "\rEnd")
  end

  test "a location filter keeps the final city even after a separated unit or field label", ctx do
    for {middle, city} <- [
          {"; Apt 4B, ", "Denver"},
          {" | Unit 4B, ", "Boston"},
          {", Location: ", "Paris"}
        ] do
      text = "Address: 42 Oak Street" <> middle <> city
      assert_workflows(text, [city], entities: [:location])
      assert_location_only(text, city, ctx, entities: [:location])
      assert {:ok, out} = Obscura.redact(text, profile: :fast, entities: [:location])
      assert out.text == "Address: 42 Oak Street" <> middle <> "[REDACTED]"
      assert {:ok, %{text: ^text}} = Obscura.redact(text, profile: :fast, entities: [:email])
    end
  end

  test "a separator after a house number preserves coverage without granting a street reader",
       ctx do
    for gap <- [" | ", " ; ", "｜", "；"] do
      value = "42" <> gap <> "Oak Street"
      text = "Address: " <> value
      assert_workflows(text, [value])
      assert_protected(text, value, ctx)

      assert {:ok, _} =
               Obscura.redact(text,
                 profile: :fast,
                 operators: %{street_address: %{type: :custom, module: Probe}}
               )

      refute_received {:location, _}
    end
  end

  property "an address record retains a street and unit through unfamiliar layouts" do
    check all(
            br <- member_of(["\n", "\r\n", "\r", "\n  "]),
            street <- member_of(["Oak Street", "Érable Lane", "Birch Road"]),
            split <- member_of([" ", " | ", " ; ", "｜", "；"]),
            middle <- member_of(["Annex 7", "Building B", "North Wing", "Tower D"]),
            unit <- integer(101..999),
            opts <- member_of([[], [entities: [:street_address]]])
          ) do
      lines = ["42" <> split <> street, middle, "Unit #{unit}", "Montréal, QC 12345"]
      text = "📮" <> br <> "Address: " <> Enum.join(lines, br) <> br <> "End"
      assert_workflows(text, lines, opts)
      assert {:ok, result} = Obscura.redact(text, [profile: :fast] ++ opts)
      assert String.ends_with?(result.text, br <> "End")
    end
  end

  property "location coverage survives street filtering and whitespace at end of input", ctx do
    check all(
            city <- member_of(["London", "San José", "Montréal"]),
            middle <- member_of([", ", "; Apt 7, ", " | Unit B, ", ", Location: ", "；Suite D, "]),
            ending <- member_of(["\n\n", "\r\n  ", "\r\n\r\n", "\n\t\n"]),
            filter <- member_of([[:location], [:location, :email]])
          ) do
      text = "📪 Address: 15 Rue de la Paix" <> middle <> city <> ending
      assert_workflows(text, ["15", "Rue de la Paix", city])
      assert_workflows(text, [city], entities: filter)
      assert_location_only(text, city, ctx, entities: filter)
    end
  end

  test "a line break after a building number preserves the street, unit and locality" do
    for gap <- ["\n", "\r\n  ", "\n\n"] do
      text = "Address: 123#{gap}Oak Street\nSuite 32\nDenver, CO 80203"
      assert {:ok, %{text: "Address: [REDACTED]"}} = Obscura.redact(text, profile: :fast)

      assert {:ok, %{data: %{note: "Address: [REDACTED]"}}} =
               Obscura.redact(%{note: text}, profile: :fast)
    end

    control = "Address: 123\nContact: Boston Road"
    assert {:ok, %{text: ^control}} = Obscura.redact(control, profile: :fast)
  end

  test "inline streets before unit delimiters retain the entire postal value" do
    for {prefix, street, city} <- [
          {"Mail to this address: ", "123 Main Street", "Denver"},
          {"Address: ", "12 Rue Victor Hugo", "Paris"}
        ] do
      text = prefix <> street <> "; Apt 4B, " <> city
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert String.starts_with?(result.text, prefix)
      for value <- [street, "Apt 4B", city], do: covered(result, text, value)
    end
  end

  test "the inline fallback protects same-line fields even after an unfamiliar suffix", ctx do
    for suffix <- [
          " | Passport: A12345678",
          ", Passport: A12345678",
          "；A12345678",
          "; Reference=A12345678"
        ] do
      text = "Address: 14 Elm Terrace, Boston" <> suffix
      assert_protected(text, "A12345678", ctx)
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      covered(result, text, "Boston")
      covered(result, text, "A12345678")
    end
  end

  test "a partial inline address never restarts the mask suffix on each fragment" do
    ops = %{street_address: %{type: :mask, keep_last: 4}}

    for input <- [
          "Mail to this address: 123 Main Street; Apt 4B, Denver",
          "Address: 14 Elm Terrace, Boston, Passport: A12345678\nEnd"
        ] do
      assert {:ok, result} = Obscura.redact(input, profile: :fast, operators: ops)
      refute result.text =~ ~r/123|14|reet|ston|A12345678/
    end
  end

  test "a location reader stops at the same full-width separators as the postal parser", ctx do
    for tail <- ["｜Passport：A12345678", "；Jane Smith"] do
      assert_location_only("Address: 123 Oak Street | Country: France" <> tail, "France", ctx)
    end
  end

  test "unusual wrapped units cannot drop their neighbours or the next locality", ctx do
    for unit <- ["Suite (4B)", "Apt4B", "Ste320", "Suite320", "Apt/Unit 4B"] do
      text = "Address: 123 Oak Street\n#{unit} | Passport: A12345678\nDenver, CO 80203\nEnd"
      assert_protected(text, "A12345678", ctx)
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      for value <- [unit, "A12345678", "Denver, CO 80203"], do: covered(result, text, value)
      assert String.ends_with?(result.text, "\nEnd")
    end
  end

  test "address protection survives public analysis, batch analysis and structured redaction" do
    for {text, protected} <- [
          {"Address: 42 Oak Street | Passport: K74200000", ["42 Oak Street", "K74200000"]},
          {"Address: 42 Oak Street\nDenver, CO\n80203", ["Denver", "CO", "80203"]},
          {"Address: 42 Oak Street\nDenver,\nCO 80203", ["Denver", "CO", "80203"]},
          {"Notes\rAddress: 42 Oak Street\rApt 7\rDenver, CO 80203",
           ["42 Oak Street", "Apt 7", "Denver", "CO", "80203"]},
          {"Address: 14 Elm Terrace, Toronto Postal Code: M5V 2T6", ["Toronto", "M5V 2T6"]},
          {"Address: 14 Elm Terrace, Toronto, Gate code: 749125", ["Toronto", "749125"]},
          {"Address: 14 Elm Terrace, Toronto, Unit: 4B", ["Toronto", "4B"]}
        ] do
      assert_workflows(text, protected)
    end
  end

  test "a wrapped ZIP is protected even after a comma and a street named Pin Oak" do
    text = "Address: 42 Pin Oak Street,\nDenver, CO\n80203"
    assert_workflows(text, ["42 Pin Oak Street", "Denver", "CO", "80203"])
    assert {:ok, spans} = Obscura.analyze(text, profile: :fast)
    assert Enum.any?(spans, &String.contains?(&1.text, "42 Pin Oak Street"))
  end

  test "coverage survives compact units and CR-only records", ctx do
    for {tail, values} <- [
          {"\nAptB\nDenver, CO 80203", ["AptB", "Denver, CO 80203"]},
          {"\nSuiteA\nDenver, CO 80203", ["SuiteA", "Denver, CO 80203"]},
          {"\nAptNo. 4\nDenver, CO 80203", ["AptNo. 4", "Denver, CO 80203"]},
          {"\rPassport: K74200000", ["K74200000"]},
          {"\rUnit 9\rToronto, ON M5V 2T6", ["Unit 9", "Toronto, ON M5V 2T6"]},
          {"\rCountry: Canada\rPassport: K74200000", ["Canada", "K74200000"]}
        ] do
      text = "Address: 42 Oak Street" <> tail
      assert_workflows(text, values)
      assert_workflows(text, values, entities: [:street_address])
      assert_protected(text, List.last(values), ctx)
    end
  end

  test "location-only results retain postal suffixes without classifying the street", ctx do
    for {city, suffix} <- [
          {"London", "SW1A 1AA"},
          {"Toronto", "M5V 2T6"},
          {"Amsterdam", "1012 AB"}
        ] do
      text = "Address: 42 Oak Street, " <> city <> " " <> suffix
      opts = [profile: :fast, entities: [:location]]
      assert_workflows(text, [city, suffix], entities: [:location])
      assert {:ok, [%{text: ^city, entity: :location}]} = Obscura.analyze(text, opts)
      assert {:ok, out} = Obscura.redact(text, opts)
      assert String.starts_with?(out.text, "Address: 42 Oak Street, ")
      assert {:ok, %{text: ^text}} = Obscura.redact(text, profile: :fast, entities: [:email])
      assert_location_only(text, city, ctx, entities: [:location])
    end
  end

  test "split and compact unit values retain the locality after a failed unit parse" do
    for unit <- ["Apt.\n3C", "Suite\n205", "AptPH", "SuitePH1"] do
      text = "Address: 42 Oak Street\n#{unit}\nDenver, CO 80203\nEnd"
      assert_workflows(text, String.split(unit, "\n") ++ ["Denver, CO 80203"])
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert String.ends_with?(result.text, "\nEnd")
    end
  end

  test "carriage returns separate credential and postal values from the street reader", ctx do
    for lines <- [
          ["PIN 81924"],
          ["Security Code 81924"],
          ["Toronto, ON, M5V 2T6"],
          ["Flat 9", "London SW1A 1AA"]
        ] do
      text = Enum.join(["Address: 42 Oak Street" | lines], "\r")
      assert_workflows(text, lines)
      assert_workflows(text, lines, entities: [:street_address])
      for line <- lines, do: assert_protected(text, line, ctx)
    end
  end

  test "a location-only selection protects postal prefixes, qualifiers and separate postcodes",
       ctx do
    for {street, tail, city} <- [
          {"42 Hauptstraße", "10115 Berlin", "Berlin"},
          {"42 Oak Street", "Paris (France)", "Paris"},
          {"42 High Street", "London, SW1A 1AA", "London"},
          {"42 Oak Street", "Denver, 80203", "Denver"},
          {"42 Oak Street", "Toronto, ON, M5V 2T6", "Toronto"}
        ] do
      text = "Address: " <> street <> ", " <> tail
      assert_workflows(text, [tail], entities: [:location])
      assert_location_only(text, city, ctx, entities: [:location])
      assert {:ok, result} = Obscura.redact(text, profile: :fast, entities: [:location])
      assert String.starts_with?(result.text, "Address: " <> street <> ", ")
    end
  end

  test "a place label cannot authorize reads of a name or secret phrase", ctx do
    for tail <- [
          "Full Name Jane Smith",
          "Mother's Maiden Name Baker",
          "Secret Phrase amber green purple"
        ],
        filter <- [[], [entities: [:location]]] do
      text = "Address: 42 Oak Street | Country: Canada " <> tail
      assert_workflows(text, ["Canada", tail], filter)
      assert_location_only(text, "Canada", ctx, filter)

      assert {:ok, result} =
               Obscura.redact(
                 text,
                 [profile: :fast, operators: %{location: %{type: :mask, keep_last: 4}}] ++ filter
               )

      refute String.ends_with?(result.text, String.slice(tail, -4..-1))
    end
  end

  test "an ambiguous location remains covered even when no reader can own it", ctx do
    for tail <- [
          "Canada Unknown Detail Jane Smith",
          "Canada Jane Smith",
          "80203",
          String.duplicate("界", 710)
        ] do
      text = "Address: 42 Oak Street, " <> tail
      assert_workflows(text, [tail], entities: [:location])

      for config <- [
            %{type: :custom, module: Probe},
            %{type: :pseudonymize, vault: ctx.vault},
            %{type: :mask, keep_last: 4}
          ] do
        assert {:ok, result} =
                 Obscura.redact(text,
                   profile: :fast,
                   entities: [:location],
                   operators: %{location: config}
                 )

        assert [%{operator: :replace}] = result.items
      end

      refute_received {:location, _}
      assert {:ok, %{size: 0}} = Vault.info(ctx.vault)
    end
  end

  test "an unverified free-form address answer stays out of raw operators", ctx do
    prefix = "What is your address? It is "

    for answer <- ["42 Oak Street Alice Green", "Full Name Alice Green", "Unknown Details"] do
      text = prefix <> answer
      assert_workflows(text, [answer], entities: [:street_address])
      assert_protected(text, answer, ctx)

      assert {:ok, _} =
               Obscura.redact(text,
                 profile: :fast,
                 operators: %{street_address: %{type: :custom, module: Probe}}
               )

      refute_received {:location, _}
    end

    assert_protected(
      "Postal address: 42 Oak Street — Confirmation number 7365921",
      "7365921",
      ctx
    )
  end

  property "wrapped units and CR-only continuations stay covered under street filters" do
    check all(
            br <- member_of(["\r", "\n", "\r\n  "]),
            label <- member_of(["Apt.", "Suite", "Flat", "Unit #", "Ste"]),
            value <- member_of(["3C", "205", "PH1", "B-12"]),
            region <- member_of(["Denver, CO 80203", "Toronto, ON, M5V 2T6", "London SW1A 1AA"]),
            code <- integer(10_000..99_999)
          ) do
      lines = [label, value, region, "Security Code #{code}"]
      text = Enum.join(["📬", "Address: 42 Oak Street" | lines], br)
      assert_workflows(text, lines, entities: [:street_address])
    end
  end

  property "postal decorations and adjacent personal fields cannot expand a city reader", ctx do
    check all(
            city <- member_of(["Montréal", "London", "São Paulo", "New York"]),
            extra <-
              member_of([
                "Full Name Ana Smith",
                "Secret Phrase amber green",
                "Mother’s Maiden Name Baker"
              ]),
            postal <- member_of(["10115 ", "80203 ", "1012 AB "]),
            suffix <- member_of([" (France)", ", ON, M5V 2T6", ", 80203"]),
            filter <- member_of([[:location], [:location, :email]])
          ) do
      for tail <- [postal <> city, city <> suffix, city <> " " <> extra] do
        text = "📪 Address: 42 Érable Lane, " <> tail
        assert_workflows(text, [tail], entities: filter)
        assert_location_only(text, city, ctx, entities: filter)
      end
    end
  end

  test "a location operator cannot recover a neighboring PIN or verification code", ctx do
    for tail <- [" PIN 81924", " - Security Code 81924", " - Verification Code 81924", " 81924"],
        filter <- [[], [entities: [:location]]] do
      text = "Address: 42 Oak Street | Country: Canada" <> tail
      assert_workflows(text, ["Canada", "81924"], filter)
      assert_location_only(text, "Canada", ctx, filter)

      for config <- [%{type: :mask, keep_last: 5}, %{type: :hash}] do
        ops = %{street_address: %{type: :replace}, location: config}
        assert {:ok, result} = Obscura.redact(text, [profile: :fast, operators: ops] ++ filter)
        assert [item] = Enum.filter(result.items, &(&1.operator == config.type))

        assert binary_part(
                 text,
                 item.source_byte_start,
                 item.source_byte_end - item.source_byte_start
               ) == "Canada"

        if config.type == :hash, do: assert(Hash.verify("Canada", item.replacement))
        if config.type == :mask, do: refute(result.text =~ "81924")
      end
    end
  end

  test "a PIN after an inline city is also outside the street reader", ctx do
    for label <- [" PIN ", " - Security Code ", " - Verification Code "] do
      for city <- ["London", ""] do
        text = "Address: 42 Oak Street, " <> city <> label <> "81924"
        assert_protected(text, "81924", ctx)
        ops = %{location: %{type: :custom, module: Probe}}

        assert {:ok, _} =
                 Obscura.redact(text, profile: :fast, entities: [:location], operators: ops)

        if city != "", do: assert_received({:location, ^city})
        refute_received {:location, _}
      end
    end
  end

  property "coverage of compact units and adjacent identifiers is independent of the street reader",
           ctx do
    check all(
            br <- member_of(["\n", "\r", "\r\n  "]),
            unit <- member_of(["AptB", "SuiteA", "SteC", "AptNo. 4", "UnitB2"]),
            spacing <- member_of([br, " | ", "; "]),
            id <- integer(10_000..99_999)
          ) do
      secret = "K74#{id}"

      text =
        "📪" <>
          br <>
          "Address: 42 Oak Street" <>
          br <>
          unit <>
          spacing <>
          "Passport: " <> secret <> br <> "Denver, CO 80203" <> br <> "End"

      assert_workflows(text, [unit, secret, "Denver, CO 80203"], entities: [:street_address])
      assert_protected(text, secret, ctx)
      assert {:ok, out} = Obscura.redact(text, profile: :fast)
      assert String.ends_with?(out.text, br <> "End")
    end
  end

  property "a location retains sensitive suffixes under entity filters without sharing them",
           ctx do
    check all(
            city <- member_of(["São Paulo", "Montréal", "London", "Amsterdam", "New York"]),
            suffix <-
              member_of([
                "M5V 2T6",
                "SW1A 1AA",
                "(SW1A 1AA)",
                "1012 AB",
                "PIN 81924",
                "- Security Code 81924"
              ]),
            filter <- member_of([[:location], [:email, :location], [:location, :street_address]]),
            separator <- member_of([", ", " | Destination: ", "; Country: "])
          ) do
      text = "Address: 42 Oak Street" <> separator <> city <> " " <> suffix
      assert_workflows(text, [city, suffix], entities: filter)

      if separator == ", " and :street_address in filter do
        # An explicit whole-address replacement also seals its city.
        ops = %{street_address: %{type: :replace}, location: %{type: :custom, module: Probe}}
        assert {:ok, _} = Obscura.redact(text, profile: :fast, operators: ops, entities: filter)
        refute_received {:location, _}
      else
        assert_location_only(text, city, ctx, entities: filter)
      end
    end
  end

  defp assert_workflows(text, protected, extra \\ []) do
    opts = [profile: :fast, include_text: false] ++ extra
    assert {:ok, direct} = Obscura.redact(text, opts)
    assert {:ok, %{data: %{note: output}}} = Obscura.redact(%{note: text}, opts)
    assert output == direct.text
    assert {:ok, spans} = Obscura.analyze(text, opts)
    assert {:ok, [[], batch]} = Obscura.analyze_many(["control", text], opts)

    for results <- [spans, batch] do
      assert {:ok, staged} = Obscura.anonymize(text, results)

      for value <- protected do
        covered(staged, text, value)
        covered(direct, text, value)
        refute String.contains?(staged.text, value)
        refute String.contains?(direct.text, value)
      end
    end
  end

  property "wrapping a locality protects the city, state and ZIP without consuming the next record" do
    check all(
            br <- member_of(["\n", "\r", "\n  ", "\r\n", "\n\n"]),
            unit <- member_of(["", "Ste1200", "Suite 18A", "Apt. 7"]),
            city <- member_of(["Saint Paul", "Denver", "Montréal"]),
            gap <- member_of([" ", "\n", "\r", "\r\n", "\t"]),
            zip <- integer(10_000..99_999)
          ) do
      street = "42 Oak Street"

      lines =
        Enum.reject(
          ["Postal address: " <> street, unit, city <> "," <> gap <> "CO", to_string(zip), "End"],
          &(&1 == "")
        )

      text = Enum.join(lines, br)
      assert_workflows(text, [street, city, "CO", to_string(zip)])
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert String.ends_with?(result.text, br <> "End")
    end
  end

  property "an unfamiliar suffix retains ambiguous fields without assigning them to a street reader",
           ctx do
    check all(
            street <- member_of(["14 Elm Terrace", "6 Place Rose", "21 Rue du Temple"]),
            sep <- member_of([", ", "  ", " / ", " — ", " "]),
            key <- member_of(["Postal Code: ", "Gate code: ", "Unit: ", "Delivery PIN: "]),
            value <- member_of(["749125", "4B", "M5V 2T6"])
          ) do
      text = "Address: " <> street <> ", Toronto" <> sep <> key <> value
      assert_workflows(text, ["Toronto", value])
      assert_protected(text, value, ctx)
    end
  end

  test "soft delimiters and full-width labels keep adjacent identifiers out of street operators",
       ctx do
    for sep <- [", ", " / ", " • ", " — ", "  ", "\t"], label <- ["Passport：", ""] do
      text = "Postal address: 303 Lincoln Ct" <> sep <> label <> "K74200202"
      assert_protected(text, "K74200202", ctx)
    end
  end

  test "a location operator cannot read or reconstruct a neighboring passport", ctx do
    for {left, right} <- [{", ", ", "}, {" | ", " / "}] do
      text =
        "Address: 42 Oak Street" <> left <> "Country: Canada" <> right <> "Passport #K74200000"

      assert_location_only(text, "Canada", ctx)

      run = fn config ->
        ops = %{street_address: %{type: :replace}, location: config}
        assert {:ok, result} = Obscura.redact(text, profile: :fast, operators: ops)
        covered(result, text, "K74200000")
        result
      end

      assert [%{replacement: hash}] =
               Enum.filter(run.(%{type: :hash}).items, &(&1.operator == :hash))

      assert Hash.verify("Canada", hash)
      masked = run.(%{type: :mask, keep_last: 4})
      assert masked.text =~ "nada"
      refute masked.text =~ "0000"
    end
  end

  defp covered(result, text, value) do
    {at, size} = :binary.match(text, value)

    for i <- at..(at + size - 1) do
      assert Enum.any?(result.items, &(&1.source_byte_start <= i and i < &1.source_byte_end))
    end
  end

  defp assert_location_only(text, value, ctx, extra \\ []) do
    ops = %{street_address: %{type: :replace}, location: %{type: :custom, module: Probe}}
    assert {:ok, spans} = Obscura.analyze(text, [profile: :fast] ++ extra)
    assert {:ok, _} = Obscura.anonymize(text, spans, operators: ops)
    assert_received {:location, ^value}
    refute_received {:location, _}

    :ok = Vault.clear(ctx.vault)
    ops = %{street_address: %{type: :replace}, location: %{type: :pseudonymize, vault: ctx.vault}}
    assert {:ok, result} = Obscura.redact(text, [profile: :fast, operators: ops] ++ extra)
    assert {:ok, %{size: 1}} = Vault.info(ctx.vault)
    assert {:ok, _} = Vault.lookup_value(ctx.vault, :location, value)
    assert {:ok, restored} = Obscura.rehydrate(result.text, vault: ctx.vault)
    assert String.contains?(restored, value)

    refute String.contains?(restored, [
             "A12345678",
             "Jane Smith",
             "K74200000",
             "81924",
             "SW1A",
             "M5V",
             "1012"
           ])
  end

  test "adjacent fields on a single line stay out of masks and address tokens", ctx do
    for tail <- [
          " | Alice Green",
          "; Other: Alice Green",
          ", Name: Alice Green",
          " Contact: Alice Green",
          "｜Alice Green",
          "；Alice Green"
        ] do
      assert_protected("Address: 4 Pine Road, Paris" <> tail, "Alice Green", ctx)
    end
  end

  test "neither a later comma nor an ambiguous unit suffix can extend an address reader", ctx do
    for tail <- [
          ", Contact: Alice Green, Paris",
          " Other: Alice Green, Paris",
          ",\nSte B Other: Alice Green",
          ",\nSuite B Alice Green"
        ] do
      assert_protected("Address: 4 Pine Road" <> tail, "Alice Green", ctx)
    end
  end

  test "an independent field on the street line cannot uncover a following apartment and city",
       ctx do
    text = "Address: 21 Stone Way | Name: Alice Green\nSuite 53\nAustin, TX 78701\nEnd"

    for value <- ["Alice Green", "Suite 53", "Austin, TX 78701"] do
      assert_protected(text, value, ctx)
    end
  end

  test "limits on cells, whitespace and bytes fail closed without splitting a code point", ctx do
    for tail <- [
          "\nOslo" <> String.duplicate(" | field", 32) <> " | Iris Hope",
          "\r\n" <> String.duplicate(" ", 320) <> "Oslo | Iris Hope",
          "\n" <> String.duplicate("界", 720) <> " | Iris Hope",
          " Oslo | " <> String.duplicate("é", 1100) <> " | Iris Hope"
        ] do
      text = "Address: 8 Elm Court," <> tail <> "\nFinal line"
      assert_protected(text, "Iris Hope", ctx)
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert String.valid?(result.text)
      assert String.ends_with?(result.text, "\nFinal line")
    end
  end

  test "postal prefixes stay bounded to the supplied span in source bytes" do
    prefix = "📦 Address: "
    address = "6 Érable Lane, Suite B, Montréal, QC 12345"
    first = byte_size(prefix)
    last = first + byte_size(address)
    label = first + byte_size("6 Érable Lane, ")
    text = prefix <> address <> " | Another field"

    assert {^last, {^label, stop}} =
             Postal.parts(text, %{byte_start: first, byte_end: byte_size(text)})

    assert stop == label + byte_size("Suite")
    assert {^last, _} = Postal.parts(text, %{byte_start: first, byte_end: last})
    assert {^first, nil} = Postal.parts(text, %{byte_start: first, byte_end: first + 4})
  end

  property "a number break and a compact or ambiguous unit cannot uncover the next line", ctx do
    check all(
            gap <- member_of(["\n", "\r\n ", "\n  ", "\n\n"]),
            street <- member_of(["Oak Road", "Érable Street", "Sunset Lane"]),
            unit <- member_of(["Suite (31A)", "Ste604", "Apt9", "Apt/Unit 7", "Suite 4B"]),
            city <- member_of(["Austin, TX 78701", "San José, CA 95112", "Portland, OR 97202"]),
            divider <- member_of([" | ", "; ", "｜", "；"])
          ) do
      text =
        "Address: 123" <>
          gap <>
          street <> gap <> unit <> divider <> "Passport: A12345678" <> gap <> city <> "\nEnd"

      assert {:ok, out} = Obscura.redact(text, profile: :fast)

      for value <- ["123" <> gap <> street, unit, "A12345678", city],
          do: covered(out, text, value)

      assert String.ends_with?(out.text, "\nEnd")
      assert_protected(text, "A12345678", ctx)
    end
  end

  property "inline fallback coverage survives unfamiliar streets and either side of the comma",
           ctx do
    check all(
            prefix <- member_of(["Address: ", "Mail to this address: ", "📬 Address: "]),
            street <- member_of(["92 Elm Terrace", "7 Rue des Fleurs", "104 Bay Place"]),
            divider <- member_of(["; ", " | ", "｜", "；"]),
            unit <- member_of(["", "Apt 4B", "Suite 65"]),
            city <- member_of(["Boston", "Lyon", "São Paulo"]),
            tail <- member_of(["Passport: A12345678", "A12345678"])
          ) do
      extra = if unit == "", do: "", else: divider <> unit
      address = street <> extra <> ", " <> city
      text = prefix <> address <> divider <> tail <> "\nEnd"
      assert {:ok, out} = Obscura.redact(text, profile: :fast)
      covered(out, text, address)
      assert String.ends_with?(out.text, "\nEnd")
      assert_protected(text, "A12345678", ctx)
    end
  end

  property "location vault access stops at every combination of field separators", ctx do
    check all(
            left <- member_of([" | ", "; ", "｜", "；", ", "]),
            right <-
              member_of([" | ", "; ", "｜", "；", ", ", " / ", " — ", " – ", " • ", "\t", "  "]),
            key <- member_of(["Country", "Birthplace", "Destination"]),
            value <- member_of(["France", "São Paulo", "Orléans"]),
            tail <-
              member_of([
                "Jane Smith",
                "Passport：A12345678",
                "Passport: A12345678",
                "Passport #A12345678",
                "Account number A12345678",
                "Ref #A12345678"
              ])
          ) do
      text = "Address: 13 Bay Drive" <> left <> key <> ": " <> value <> right <> tail
      assert_location_only(text, value, ctx)
    end
  end

  property "the parser never authorizes independent fields after a unit or locality", ctx do
    check all(
            address <-
              member_of(["15 Iris Road", "18 Bay St., Apt #2", "42 High Street,\nSuite D"]),
            break <- member_of([" ", "\r\n ", "\n\n", "\n"]),
            city <- member_of(["York", "Zürich", "São Paulo", "Łódź"]),
            delimiter <- member_of(["|", " ; ", "；", "｜", " |\t"]),
            label <- member_of(["", "Beneficiario: ", "Responsable=", "Contact: "]),
            value <- member_of(["Greta West", "María Río", "雨 森", "RQ-91381"]),
            extra <- member_of(["", " | Name: Second Person", "; Email: other@example.org"])
          ) do
      text =
        "Address: " <> address <> "," <> break <> city <> delimiter <> label <> value <> extra

      assert_protected(text, value, ctx)
    end
  end

  defp assert_protected(input, value, ctx) do
    {start, size} = :binary.match(input, value)

    for config <- [%{type: :pseudonymize, vault: ctx.vault}, %{type: :mask, keep_last: 4}] do
      opts = [profile: :fast, operators: %{street_address: config}]
      assert {:ok, result} = Obscura.redact(input, opts)
      assert {:ok, restored} = Obscura.rehydrate(result.text, vault: ctx.vault)
      refute String.contains?(restored, value)

      for i <- start..(start + size - 1) do
        assert [%{operator: :replace}] =
                 Enum.filter(
                   result.items,
                   &(&1.source_byte_start <= i and i < &1.source_byte_end)
                 )
      end
    end
  end
end
