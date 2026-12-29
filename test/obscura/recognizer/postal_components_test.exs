defmodule Obscura.Recognizer.PostalComponentsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Internal.CoverageSpan
  alias Obscura.Recognizer.Postal.Components
  alias Obscura.Vault

  @opts [profile: :fast, entities: [:street_address], telemetry: false]

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, _) do
      send(self(), {:street_read, value})
      {:ok, "[STREET]"}
    end
  end

  property "street, unit and ZIP each own only their UTF-8 source bytes" do
    check all(
            cue <- member_of(["Meet at ", "Ship to ", "Street address is ", "**Address:** "]),
            number <- integer(1..99_999),
            street <-
              member_of(["Église Rd", "O’Connell Street", "East 17th Ave", "São Paulo Drive"]),
            unit <- member_of(["Apt. 3B", "Suite #401", "Unit A9"]),
            gap <- member_of([", ", "\n", "\r\n  "]),
            suffix <-
              member_of([
                " | PIN: 83942",
                "; Name: Jane Rose",
                " — Email: ivy@example.org",
                "\nOrder ID: 97123"
              ])
          ) do
      prefix = "📬 " <> cue
      value = "#{number} #{street}"
      input = prefix <> value <> gap <> unit <> ", Denver, CO 80203" <> suffix
      expected = [value, unit, "80203"]

      assert_spans(input, expected)
      ops = %{street_address: %{type: :custom, module: Reader}}
      assert {:ok, result} = Obscura.redact(input, Keyword.put(@opts, :operators, ops))

      assert result.text ==
               prefix <> "[STREET]" <> gap <> "[STREET], Denver, CO [STREET]" <> suffix

      for component <- expected, do: assert_received({:street_read, ^component})
      refute_received {:street_read, _}
    end
  end

  property "quoted blocks with a unit and postal locality exclude quote markers and adjacent fields" do
    check all(
            quote <- member_of([">", "> ", "  >  "]),
            newline <- member_of(["\n", "\r\n"]),
            street <- member_of(["Cedar Grove", "Côte 17", "West 12th Street"]),
            unit <- member_of(["Suite 4", "Apt. 8B"]),
            place <- member_of([["Seattle, WA 98101"], ["Seattle", "Washington 98101"]])
          ) do
      lines = ["81 " <> street, unit] ++ place ++ ["Account: 99271"]
      text = "Contact" <> newline <> Enum.map_join(lines, newline, &(quote <> &1))
      assert_spans(text, ["81", street, unit, "98101"])
      assert {:ok, result} = Obscura.redact(text, @opts)
      assert result.text =~ "Seattle"
      assert result.text =~ "Account: 99271"
      assert length(String.split(result.text, quote)) == length(lines) + 1
      refute result.text =~ "98101"
    end
  end

  property "bare numbers, incomplete blocks and unrelated identifiers stay outside the address rule" do
    check all(
            digits <- integer(10_000..99_999),
            label <-
              member_of(["ID", "SSN", "PIN", "Order", "Passport", "Account", "Invoice", "Phone"]),
            separator <- member_of([": ", " = ", " ", " #"])
          ) do
      other = label <> separator <> Integer.to_string(digits)

      for input <- [
            other,
            "Suite #{digits}",
            "at #{digits} items",
            "At 10 AM Dr. Smith will call",
            "Meet at 2 PM Dr. Chen",
            "at #{digits} #{label} Drive",
            "42 Pine Grove\nUnit 4\n#{other}",
            "42 Pine Grove\nUnit 4\nSeattle\n#{other}",
            "Version 1.2.#{digits}"
          ] do
        assert_spans(input, [])
      end

      assert_spans("Ship to 24 Lake Rd, #{label}, ID #{digits}", ["24 Lake Rd"])
      assert_spans("Ship to 24 Lake Rd\n#{other}", ["24 Lake Rd"])
    end
  end

  test "vault tokens for independent components round-trip without storing adjacent credentials" do
    {:ok, vault} = Vault.Memory.start_link()
    input = "Ship to 77 Elm St., Suite 201, Boston, MA 02108 | Password: test-secret"
    ops = %{street_address: %{type: :pseudonymize, vault: vault}}
    assert {:ok, result} = Obscura.redact(input, Keyword.put(@opts, :operators, ops))
    assert result.text =~ "Password: test-secret"

    values =
      Enum.map(result.items, fn item ->
        assert {:ok, record} = Vault.lookup_token(vault, item.replacement)
        record.value
      end)

    assert values == ["77 Elm St", "Suite 201", "02108"]
    assert {:ok, ^input} = Obscura.rehydrate(result.text, vault: vault)
  end

  test "default redaction routes an adjacent email to its own vault" do
    {:ok, addresses} = Vault.Memory.start_link()
    {:ok, emails} = Vault.Memory.start_link()

    operators = %{
      street_address: %{type: :pseudonymize, vault: addresses},
      email: %{type: :pseudonymize, vault: emails}
    }

    input = "Meet at 90 Orchard Lane, Unit 4 | Email: ivy@example.org"
    assert {:ok, result} = Obscura.redact(input, profile: :fast, operators: operators)
    assert [street, unit, email] = result.items
    assert {:ok, %{value: "90 Orchard Lane"}} = Vault.lookup_token(addresses, street.replacement)
    assert {:ok, %{value: "Unit 4"}} = Vault.lookup_token(addresses, unit.replacement)
    assert {:ok, %{value: "ivy@example.org"}} = Vault.lookup_token(emails, email.replacement)
    assert {:ok, %{size: 2}} = Vault.info(addresses)
    assert {:ok, %{size: 1}} = Vault.info(emails)
  end

  test "a secondary match cannot grant access inside an existing field or its coverage" do
    text = "42 Oak Street\nShip to 57 Pine Street\nSend to 9 Fir Lane"
    {pos, size} = :binary.match(text, "57 Pine Street")
    field = %{byte_start: 0, byte_end: 13, coverage: [CoverageSpan.new(pos, pos + size)]}
    assert [_, _, _] = Components.scan(text, [])
    assert Components.scan(text, [field]) == [:binary.match(text, "9 Fir Lane")]
    assert_spans("Address: 42 Oak Street, Denver, CO 80203", ["42 Oak Street, Denver, CO 80203"])
  end

  test "existing inline coverage keeps credentials out of street callbacks" do
    input = "📬 Street address: 1 Église Rd, Apt. 3B, Denver, CO 80203 | PIN: 83942"
    ops = %{street_address: %{type: :custom, module: Reader}}
    assert {:ok, result} = Obscura.redact(input, Keyword.put(@opts, :operators, ops))
    refute result.text =~ "83942"
    refute result.text =~ "80203"
    refute_received {:street_read, _}
  end

  test "postal box and ZIP cues require complete bounded values" do
    for box <- ["P.O. Box 782", "PSC 14, Box 512\nAPO AE 09123", "Unit 6 Box 345\r\nFPO AP 96222"] do
      assert_spans("Mail to " <> box <> " | PIN: 12345", [box])
    end

    assert_spans("My ZIP code is 12345-6789.", ["12345-6789"])
    assert_spans("ZIP: 12345-6789", ["12345-6789"])
    assert_spans("ZIP code is 123456. P.O. Box 1234567. Unit 1 Box 23", [])
    assert_spans("Send to 9 Lake Rd@example.org or at 3 Pine Street.com", [])
    assert_spans("42 Oak St, Denver, CO 80203", ["42 Oak St", "80203"])

    assert {:ok, []} =
             Obscura.analyze("Meet at 42 Oak Street", profile: :fast, entities: [:email])
  end

  defp assert_spans(text, expected) do
    assert {:ok, spans} = Obscura.analyze(text, @opts)
    assert Enum.map(spans, & &1.text) == expected

    assert Enum.map(spans, &binary_part(text, &1.byte_start, &1.byte_end - &1.byte_start)) ==
             expected
  end
end
