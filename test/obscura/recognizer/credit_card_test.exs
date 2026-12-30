defmodule Obscura.Recognizer.CreditCardTest do
  use ExUnit.Case, async: true

  @opts [entities: [:credit_card]]
  @short "501800000009"
  @ambiguous "060400000000"

  test "recognizes 12-digit cards in Maestro ranges without a label" do
    for number <- [@short, "561200000009", "587400000002", "630400000000", "676200000005"] do
      assert {:ok, [%{text: ^number, entity: :credit_card}]} = Obscura.analyze(number)
      assert {:ok, %{text: "[CREDIT_CARD]"}} = Obscura.redact(number)
    end
  end

  test "requires local card evidence for other short numbers" do
    for label <- ["Card #", "credit card number is", "CC:", "debit_card_number=", "PAN:"] do
      assert {:ok, [%{text: @ambiguous}]} = Obscura.analyze(label <> " " <> @ambiguous, @opts)
    end

    for text <- [
          @ambiguous,
          "Card was replaced. Reference: #{@ambiguous}",
          "card: 000000000000",
          "Card: 501800000008",
          "Invoice number #{@short}",
          "Phone: #{@short}",
          "+#{@short}",
          "ref#{@short}",
          "#{@short}x",
          "CVV 123",
          "CVC: 1234"
        ] do
      assert {:ok, []} = Obscura.analyze(text, @opts)
    end
  end

  test "keeps original byte offsets, validation and punctuation without retaining text" do
    for sep <- ["-", " ", "\u00A0", "\u202F"] do
      prefix = "Zoë 💳 "
      value = Enum.join(~w(5018 0000 0009), sep)
      text = prefix <> value <> "-end"
      opts = [include_text: false, explain: true] ++ @opts
      assert {:ok, [[span]]} = Obscura.analyze_many([text], opts)
      assert span.byte_start == byte_size(prefix)
      assert span.byte_end == byte_size(prefix <> value)
      assert span.text == nil
      assert span.metadata.validator == :luhn
      assert span.explanation.validation == :valid
      assert {:ok, %{text: "Zoë 💳 [CREDIT_CARD]-end"}} = Obscura.redact(text, opts)
    end
  end

  test "covers the whole number in nested inputs and respects exact allow lists" do
    text = "Card: #{@ambiguous}, backup #{@short}."

    assert {:ok, %{data: %{notes: ["Card: [CREDIT_CARD], backup [CREDIT_CARD]."]}}} =
             Obscura.redact(%{notes: [text]})

    opts = [allow_list: [%{entity: :credit_card, values: [@short]}]] ++ @opts
    assert {:ok, [%{text: @ambiguous}]} = Obscura.analyze(text, opts)
  end

  test "recovers a compact card beside separate digits without taking arbitrary substrings" do
    for {text, masked} <- [
          {"4111111111111111 123", "[CREDIT_CARD] 123"},
          {"123 4111111111111111", "123 [CREDIT_CARD]"},
          {"411111111111 1111", "[CREDIT_CARD]"},
          {"4111111111111111110", "[CREDIT_CARD]"}
        ] do
      assert {:ok, %{text: ^masked}} = Obscura.redact(text, @opts)
    end

    for value <- ["41111111111111111234", "4111111111111112", "4111--1111-1111-1111"] do
      assert {:ok, []} = Obscura.analyze(value, @opts)
    end
  end
end
