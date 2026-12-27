defmodule Obscura.Recognizer.PostalTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.Postal
  alias Obscura.Vault

  setup do
    {:ok, vault} = Vault.Memory.start_link()
    {:ok, vault: vault}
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
