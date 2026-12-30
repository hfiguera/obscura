defmodule Obscura.Validator.IBANTest do
  use ExUnit.Case, async: true

  alias Obscura.Validator.IBAN

  test "validates supported fixture countries" do
    assert IBAN.valid?("DE89370400440532013000")
    assert IBAN.valid?("GB82 WEST 1234 5698 7654 32")
    assert IBAN.valid?("FR1420041010050500013M02606")
    assert IBAN.valid?("NL91ABNA0417164300")
  end

  test "rejects invalid checksum and unsupported countries" do
    refute IBAN.valid?("DE00370400440532013000")
    refute IBAN.valid?("ZZ89370400440532013000")
  end

  test "accepts a checksum-valid witness for every registered layout" do
    assert map_size(IBAN.formats()) == 89

    for {country, mask} <- IBAN.formats() do
      bban =
        mask |> String.replace("n", "5") |> String.replace("a", "B") |> String.replace("c", "X")

      value = account(country, bban)
      assert IBAN.valid?(value), country
      assert {:ok, [%{entity: :iban, text: ^value}]} = Obscura.analyze(value, entities: [:iban])
      refute IBAN.valid?(country <> "00" <> bban)
    end
  end

  test "checks national lengths and BBAN character classes independently of MOD-97" do
    assert IBAN.valid?("NO9386011117947")
    assert IBAN.valid?("IT60X0542811101000000123456")
    assert IBAN.valid?("XK051212012345678906")

    for {country, bban} <- [
          {"DE", "A70400440532013000"},
          {"GB", "123412345698765432"},
          {"GB", "WEST1234569876543A"},
          {"ES", "2100041845020005133"},
          {"NO", "860111179470"},
          {"ZZ", "370400440532013000"}
        ] do
      refute IBAN.valid?(account(country, bban))
    end
  end

  test "rejects noncanonical check digits even when the remainder is one" do
    for value <- ~w(DE99000000000000000030 DE01000000000000000048 DE00000000000000000066) do
      refute IBAN.valid?(value)
    end
  end

  # Generate check digits using a single arbitrary-precision integer.
  defp account(country, bban) do
    number =
      for <<ch <- bban <> country <> "00">>, into: "" do
        if ch in ?0..?9, do: <<ch>>, else: Integer.to_string(ch - ?A + 10)
      end

    check = 98 - rem(String.to_integer(number), 97)
    country <> String.pad_leading(Integer.to_string(check), 2, "0") <> bban
  end
end
