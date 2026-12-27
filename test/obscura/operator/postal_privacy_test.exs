defmodule Obscura.Operator.PostalPrivacyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defmodule Probe do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, opts) do
      send(opts.pid, {:read, value})
      {:ok, "[PRIVATE]"}
    end
  end

  setup do
    {:ok, address} = Memory.start_link()
    {:ok, fallback} = Memory.start_link()
    {:ok, address: address, fallback: fallback}
  end

  test "a comma before a line break still protects the city with or without the street rule" do
    for gap <- ["\n", "\r\n", " \r\n  "], city <- ["Denver", "New York"] do
      input = "Address: 123 Oak Street," <> gap <> city
      assert {:ok, result} = Obscura.redact(input, profile: :fast)
      refute result.text =~ city
      assert {:ok, [location]} = Obscura.analyze(input, profile: :fast, entities: [:location])
      assert location.text == city
      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: input}, profile: :fast)
      assert safe == result.text
    end
  end

  test "an apartment number cannot let the fallback mask or callback read the city" do
    for tail <- ["Apt #4, Lima", "Suite #405, Rome", "Denver, Colorado"] do
      assert_masked("123 Oak Street, " <> tail, [])
    end
  end

  test "unit punctuation cannot authorize another mask, callback or vault", ctx do
    for unit <- ["Fl. 2", "Bldg. B", "Unit: 1", "Apt: 4", "P.O. Box 4", "Unit No. 6"] do
      address = "123 Oak Street, " <> unit <> ", Lima"
      assert_masked(address, [])
      assert_token(address, ctx, :vault, [])
      assert_no_fallback_token(address, ctx)
    end
  end

  defp assert_no_fallback_token(address, ctx) do
    ops = %{
      street_address: %{type: :mask, keep_last: 1},
      default: %{type: :pseudonymize, vault: ctx.fallback}
    }

    assert {:ok, result} = Obscura.redact("Address: " <> address, profile: :fast, operators: ops)
    assert {:ok, %{size: 0}} = Vault.info(ctx.fallback)
    refute result.text =~ "Lima"
  end

  test "wrapped city labels and ZIP annotations do not expose the locality" do
    for tail <- [
          "\n\nDenver",
          "\r\n\r\nDenver",
          "\nCity: Denver",
          "\nCity=Denver",
          "\nDenver (ZIP: 80202)",
          "\nDenver - ZIP: 80202",
          "\nDenver; CO 80202",
          "\nDenver | CO 80202",
          "\nLima; Peru"
        ] do
      input = "Address: 123 Oak Street," <> tail
      assert {:ok, result} = Obscura.redact(input, profile: :fast)
      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: input}, profile: :fast)
      assert result.text == safe
      refute safe =~ ~r/Denver|80202|Lima|Peru/
    end
  end

  test "wrapped postal and contact values stay covered even when no rule recognizes the full field" do
    for {tail, values} <- [
          {"City: Toronto Province: Ontario Postal Code: M5V 2T6",
           ["Toronto", "Ontario", "M5V 2T6"]},
          {"Denver State: CO ZIP: 80202", ["Denver", "CO", "80202"]},
          {"City: Denver State: CO ZIP: 80202", ["Denver", "CO", "80202"]},
          {"Seattle WA | 98101", ["Seattle WA", "98101"]},
          {"London | Postal Code: SW1A 1AA", ["London", "SW1A 1AA"]},
          {"Denver | Contact: Jane Smith", ["Denver", "Jane Smith"]},
          {"Denver | Passport: A12345678", ["Denver", "A12345678"]},
          {"Denver | Where: New York", ["Denver", "New York"]}
        ] do
      input = "Address: 123 Oak Street,\n" <> tail
      assert {:ok, result} = Obscura.redact(input, profile: :fast)
      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: input}, profile: :fast)
      assert result.text == safe
      for value <- values, do: assert_covered(input, value, result.items)
    end
  end

  test "an unlabelled name after the city cannot enter the address operator", ctx do
    for tail <- [
          " | Jane Smith",
          " | Jane Smith | Phone: 202-555-0188",
          "; Jane Smith",
          " | Jane Smith, CO 80202",
          " | Jane Smith: 1234"
        ] do
      assert_isolated("123 Oak Street,\nDenver", tail, "Jane Smith", ctx, [])
    end
  end

  test "unrecognized fields in a structured leaf stay out of both address and default readers",
       ctx do
    address = "123 Oak Street,\nDenver"
    input = %{note: "Address: " <> address <> " | Jane Smith"}

    for fallback <- [
          %{type: :custom, module: Probe, options: %{pid: self()}},
          %{type: :pseudonymize, vault: ctx.fallback}
        ] do
      ops = %{street_address: %{type: :pseudonymize, vault: ctx.address}, default: fallback}
      assert {:ok, %{data: %{note: text}}} = Obscura.redact(input, profile: :fast, operators: ops)
      assert {:ok, restored} = Obscura.rehydrate(text, vault: ctx.address)
      assert restored == "Address: " <> address <> "[REDACTED]"
      refute_received {:read, _}
      assert {:ok, %{size: 0}} = Vault.info(ctx.fallback)
    end
  end

  test "postal blocks matched before city extension respect the same delimiter", ctx do
    assert_isolated("123 Oak Street\nDenver", " | Jane Smith, CO 80202", "Jane Smith", ctx, [])
    assert_isolated("123 Oak Street,\nSterling", " | Jane Smith", "Jane Smith", ctx, [])
  end

  test "cutting a wrapped suite at a delimiter preserves a following postal line" do
    input = "Address: 123 Oak Street,\nSuite B | Jane Smith\nDenver, CO 80202\nNext line"
    assert {:ok, result} = Obscura.redact(input, profile: :fast)

    for value <- ["Jane Smith", "Denver, CO 80202"],
        do: assert_covered(input, value, result.items)

    assert String.ends_with?(result.text, "\nNext line")
  end

  test "coverage is confined to redaction even when only the inline street rule matches" do
    input = "Address: 123 Oak Terrace,\nDenver | Jane Smith"
    assert {:ok, result} = Obscura.redact(input, profile: :fast)
    assert_covered(input, "Jane Smith", result.items)

    assert {:ok, spans} = Obscura.analyze(input, profile: :fast, entities: [:street_address])
    assert {:ok, limited} = Obscura.anonymize(input, spans)
    assert String.ends_with?(limited.text, "Denver | Jane Smith")
  end

  test "a callback assigned to a following phone still receives exactly that phone" do
    text = "Address: 123 Oak Street,\nDenver | Jane Smith | Phone: 202-555-0188\nNext line"
    ops = %{phone: %{type: :custom, module: Probe, options: %{pid: self()}}}
    assert {:ok, result} = Obscura.redact(text, profile: :fast, operators: ops)
    assert_received {:read, "202-555-0188"}
    refute_received {:read, _}
    assert String.ends_with?(result.text, "[PRIVATE]\nNext line")
    assert_covered(text, "Jane Smith", result.items)
  end

  property "separate wrapped fields are covered without granting the street operator access",
           ctx do
    check all(
            gap <- member_of(["\n", "\r\n  ", "\n\n", "\r\n\t\r\n"]),
            city <- member_of(["Denver", "San José", "New York", "Seattle WA"]),
            separator <- member_of([" | ", "; ", "|", " ;\t"]),
            label <- member_of(["", "Contact: ", "Name=", "Patient: "]),
            name <- member_of(["Jane Smith", "Mary Jones", "Zoë García"]),
            suffix <- member_of(["", " | Phone: 202-555-0188"]),
            policy <-
              member_of([
                [],
                [conflict_strategy: :prefer_longer],
                [conflict_strategy: :prefer_higher_confidence]
              ])
          ) do
      address = "123 Oak Street," <> gap <> city
      assert_isolated(address, separator <> label <> name <> suffix, name, ctx, policy)
    end
  end

  property "multiple postal labels cannot leave a gap on a wrapped line" do
    check all(
            gap <- member_of(["\n", "\r\n  ", "\n\n"]),
            sep <- member_of([" ", " | ", "; "]),
            mark <- member_of([": ", "=", " : "]),
            {city, region, postal} <-
              member_of([{"Toronto", "Ontario", "M5V 2T6"}, {"Montréal", "Québec", "H2X 1Y4"}])
          ) do
      line =
        Enum.join(
          ["City" <> mark <> city, "Province" <> mark <> region, "Postal Code" <> mark <> postal],
          sep
        )

      input = "Address: 123 Oak Street," <> gap <> line
      assert {:ok, result} = Obscura.redact(input, profile: :fast)
      for value <- [city, region, postal], do: assert_covered(input, value, result.items)
    end
  end

  defp assert_isolated(address, tail, name, ctx, policy) do
    input = "Address: " <> address <> tail

    for op <- [
          %{type: :mask, keep_last: 4},
          %{type: :custom, module: Probe, options: %{pid: self()}},
          %{type: :pseudonymize, vault: ctx.address}
        ] do
      opts = [profile: :fast, operators: %{street_address: op}] ++ policy
      assert {:ok, result} = Obscura.redact(input, opts)
      assert_covered(input, name, result.items)
      [first | _] = result.items
      assert first.source_byte_end == byte_size("Address: " <> address)

      case op.type do
        :mask ->
          assert String.ends_with?(first.replacement, String.slice(address, -4, 4))

        :custom ->
          assert_received {:read, ^address}

        :pseudonymize ->
          assert {:ok, %{value: ^address}} = Vault.lookup_token(ctx.address, first.replacement)
          assert {:ok, restored} = Obscura.rehydrate(result.text, vault: ctx.address)
          refute restored =~ name
      end

      refute_received {:read, _}
    end
  end

  defp assert_covered(input, value, items) do
    {start, size} = :binary.match(input, value)

    for byte <- start..(start + size - 1) do
      assert Enum.any?(
               items,
               &(&1.operator == :replace and &1.source_byte_start <= byte and
                   byte < &1.source_byte_end)
             ),
             "uncovered byte #{byte} in #{inspect(input)}"
    end
  end

  test "a wrapped unit does not shorten an existing multiline address", ctx do
    for unit <- ["Suite B", "Apt A", "Suite #405"], gap <- ["\n", ",\n", ",\r\n"] do
      address = "123 Oak Street,\n" <> unit <> gap <> "Denver, CO 80202"

      assert {:ok, %{text: "Address: [REDACTED]"}} =
               Obscura.redact("Address: " <> address, profile: :fast)

      assert_token(address, ctx, :vault, [])
    end
  end

  property "blank lines and city or ZIP labels keep the full postal continuation covered" do
    check all(
            newline <- member_of(["\n", "\r\n"]),
            count <- integer(1..4),
            indent <- member_of(["", "  ", "\t"]),
            label <- member_of(["", "City: ", "CITY=", "city : "]),
            city <- member_of(["Denver", "Lima", "New York", "San José"]),
            zip <- member_of(["", " (ZIP: 80202)", " - ZIP: 80202", " ZIP Code=80202-1234"])
          ) do
      gap = String.duplicate(newline <> indent, count)
      text = "Address: 123 Oak Street," <> gap <> label <> city <> zip
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert result.text == "Address: [REDACTED]"
      assert {:ok, [location]} = Obscura.analyze(text, profile: :fast, entities: [:location])
      assert location.text == city
    end
  end

  test "state and ZIP remain in the address vault and distinguish tokens", ctx do
    for default <- [:fallback, :vault] do
      tokens =
        for tail <- ["Denver, CO 80202", "Denver, CO 80203", "Seattle WA 98101"] do
          assert_token("123 Oak Street, " <> tail, ctx, default, [])
        end

      assert MapSet.size(MapSet.new(tokens)) == 3
    end
  end

  defp addresses do
    gen all(
          street <- member_of(["123 Oak Street", "12 Main Rd.", "45 Elm Avenue"]),
          unit <-
            member_of([
              "",
              ", Apt #4",
              ", Suite #405",
              " Ste. 5B",
              ", Unit 10",
              ", #203",
              ", Fl. 2",
              ", Unit: 1",
              ", Bldg. B",
              ", Unit No. 6",
              ",\nSuite B",
              ",\r\nApt #405"
            ]),
          gap <- member_of([", ", ",\n", ",\r\n  ", ",\n  \n", ",\r\n\r\nCity: ", ",\nCity="]),
          city <- member_of(["Lima", "New York", "St. Louis", "San José"]),
          state <- member_of(["", " NY", ", CO", ", New York"]),
          zip <- member_of(["", " 12345", " 12345-6789"])
        ) do
      street <> unit <> gap <> city <> state <> zip
    end
  end

  property "postal components stay under the address mask and in its vault across formats", ctx do
    check all(
            address <- addresses(),
            policy <-
              member_of([
                [],
                [conflict_strategy: :prefer_longer],
                [conflict_strategy: :prefer_higher_confidence]
              ])
          ) do
      assert_masked(address, policy)
      assert_token(address, ctx, :vault, policy)
    end
  end

  property "a separate field after the postal block still has its own protection", ctx do
    check all(address <- addresses(), separator <- member_of([" | ", "; ", ", "])) do
      prefix = "Address: " <> address <> separator <> "Birthplace: "
      ops = %{street_address: %{type: :pseudonymize, vault: ctx.address}}
      assert {:ok, result} = Obscura.redact(prefix <> "Toronto", profile: :fast, operators: ops)
      assert {:ok, restored} = Obscura.rehydrate(result.text, vault: ctx.address)
      assert restored == prefix <> "[REDACTED]"
    end
  end

  property "an uncertain unit cannot grant a fallback operator access to a city", ctx do
    check all(
            unit <-
              member_of([
                "Floor 2",
                "Building 2",
                "Apt 2/3",
                "Wing 4 west",
                "Wing: 2",
                "Level No. 5",
                "Bloc. C",
                "Level=4"
              ]),
            city <- member_of(["Lima", "Rome", "New York"]),
            outer <-
              member_of([
                %{type: :mask, keep_last: 1},
                %{type: :pseudonymize, vault: ctx.address}
              ]),
            fallback <-
              member_of([
                %{type: :mask, keep_last: 4},
                %{type: :custom, module: Probe, options: %{pid: self()}},
                %{type: :pseudonymize, vault: ctx.fallback}
              ])
          ) do
      text = "Address: 123 Oak Street, " <> unit <> ", " <> city
      :ok = Vault.clear(ctx.fallback)
      ops = %{street_address: outer, default: fallback}
      assert {:ok, result} = Obscura.redact(text, profile: :fast, operators: ops)
      assert String.ends_with?(result.text, "[REDACTED]")
      refute_received {:read, _}
      assert {:ok, %{size: 0}} = Vault.info(ctx.fallback)
      assert {:ok, restored} = Obscura.rehydrate(result.text, vault: ctx.address)
      refute restored =~ city
    end
  end

  defp assert_masked(address, policy) do
    for fallback <- [
          %{type: :mask, keep_last: 4},
          %{type: :custom, module: Probe, options: %{pid: self()}}
        ] do
      ops = %{street_address: %{type: :mask, keep_last: 1}, default: fallback}
      opts = [profile: :fast, operators: ops] ++ policy
      assert {:ok, result} = Obscura.redact("Address: " <> address, opts)
      refute_received {:read, _}

      assert result.text ==
               "Address: " <>
                 String.duplicate("*", String.length(address) - 1) <> String.last(address)
    end
  end

  defp assert_token(address, ctx, default, policy) do
    ops = %{street_address: %{type: :pseudonymize, vault: ctx.address}}

    ops =
      if default == :vault,
        do: Map.put(ops, :default, %{type: :pseudonymize, vault: ctx.fallback}),
        else: ops

    input = "Address: " <> address
    assert {:ok, result} = Obscura.redact(input, [profile: :fast, operators: ops] ++ policy)
    assert {:ok, %{size: 0}} = Vault.info(ctx.fallback)
    assert {:ok, ^input} = Obscura.rehydrate(result.text, vault: ctx.address)
    assert [%{entity: :street_address, replacement: token}] = result.items
    assert {:ok, %{value: ^address}} = Vault.lookup_token(ctx.address, token)
    token
  end
end
