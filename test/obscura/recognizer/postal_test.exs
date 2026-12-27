defmodule Obscura.Recognizer.PostalTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.Postal
  alias Obscura.Vault

  setup do
    {:ok, vault} = Vault.Memory.start_link()
    {:ok, vault: vault}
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

  defp covered(result, text, value) do
    {at, size} = :binary.match(text, value)

    for i <- at..(at + size - 1) do
      assert Enum.any?(result.items, &(&1.source_byte_start <= i and i < &1.source_byte_end))
    end
  end

  defp assert_location_only(text, value, ctx) do
    :ok = Vault.clear(ctx.vault)
    ops = %{street_address: %{type: :replace}, location: %{type: :pseudonymize, vault: ctx.vault}}
    assert {:ok, result} = Obscura.redact(text, profile: :fast, operators: ops)
    assert {:ok, %{size: 1}} = Vault.info(ctx.vault)
    assert {:ok, _} = Vault.lookup_value(ctx.vault, :location, value)
    assert {:ok, restored} = Obscura.rehydrate(result.text, vault: ctx.vault)
    assert String.contains?(restored, value)
    refute String.contains?(restored, ["A12345678", "Jane Smith"])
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
            left <- member_of([" | ", "; ", "｜", "；"]),
            right <- member_of([" | ", "; ", "｜", "；"]),
            key <- member_of(["Country", "Birthplace", "Destination"]),
            value <- member_of(["France", "São Paulo", "Orléans"]),
            tail <- member_of(["Jane Smith", "Passport：A12345678", "Passport: A12345678"])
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
