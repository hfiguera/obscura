defmodule Obscura.Recognizer.IBANTest do
  use ExUnit.Case, async: true

  @gb "GB82WEST12345698765432"
  @es "ES9121000418450200051332"

  test "preserves prose on both sides and finds consecutive accounts" do
    text = "Funds from #{@gb} arrived at #{@es} today."
    expected = "Funds from [IBAN] arrived at [IBAN] today."
    assert {:ok, %{text: ^expected}} = Obscura.redact(text)
    assert {:ok, %{data: %{notes: [^expected]}}} = Obscura.redact(%{notes: [text]})
    assert {:ok, %{text: "[IBAN] [IBAN]"}} = Obscura.redact(@gb <> " " <> @es)
  end

  test "keeps the previously accepted spacing within and after the check digits" do
    for number <- [
          "GB82  WEST 1234 5698 7654 32",
          "GB 82 WEST 1234 5698 7654 32",
          "GB8 2WEST12345698765432"
        ] do
      assert {:ok, %{text: "[IBAN]"}} = Obscura.redact(number)
    end
  end

  test "a bad candidate cannot hide a valid start inside its span" do
    # Guatemala takes 24 alphanumeric BBAN characters, exactly the length of a Spanish IBAN.
    assert {:ok, %{text: "GT00 [IBAN]."}} = Obscura.redact("GT00 #{@es}.")
  end

  test "reports original UTF-8 byte offsets for mixed case and print spacing" do
    prefix = "Zoë 💳 from "

    for space <- [" ", "\u00A0", "\u202F"] do
      number = Enum.join(~w(gB82 West 1234 5698 7654 32), space)
      text = prefix <> number <> " was received."
      opts = [entities: [:iban], include_text: false, explain: true]
      assert {:ok, [[span]]} = Obscura.analyze_many([text], opts)
      assert span.byte_start == byte_size(prefix)
      assert span.byte_end == byte_size(prefix <> number)
      assert span.text == nil
      assert span.source_entity == "IBAN_CODE"
      assert span.explanation.validation == :valid
      assert span.metadata.validator == :iban_checksum
      assert {:ok, %{text: masked}} = Obscura.redact(text, opts)
      assert masked == prefix <> "[IBAN] was received."
    end
  end

  test "respects the allow list for exact spans in prose" do
    opts = [entities: [:iban], allow_list: [%{entity: :iban, values: [@gb]}]]
    assert {:ok, []} = Obscura.analyze("from #{@gb} today", opts)
  end

  test "rejects embedded, malformed and truncated candidates" do
    for value <- [
          "é" <> @gb,
          @gb <> "ê",
          @gb <> "1",
          "GB82-WEST-1234-5698-7654-32",
          "GB82WEST1234569876543",
          "GB82\nWEST12345698765432",
          "GB83WEST12345698765432",
          "DEUTDEFF"
        ] do
      assert {:ok, []} = Obscura.analyze(value, entities: [:iban])
    end
  end
end
