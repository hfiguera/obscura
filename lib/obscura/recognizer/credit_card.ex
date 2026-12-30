defmodule Obscura.Recognizer.CreditCard do
  @moduledoc false
  @behaviour Obscura.Recognizer

  alias Obscura.Recognizer.Pattern
  alias Obscura.Validator.CreditCard

  @field ~r/([a-z]+)(?:[ _-]+(?:number|no\.?|num|id))?(?: +is)?[ \t:#=.-]*\z/i
  @card_labels ~w(card cc pan maestro cirrus)
  @other_labels ~w(phone tel mobile fax order tracking invoice reference)

  @impl true
  def name, do: :credit_card

  @impl true
  def supported_entities, do: [:credit_card]

  @impl true
  def entity, do: :credit_card

  @impl true
  def analyze(text, opts) do
    matches =
      CreditCard.pattern()
      |> Regex.scan(text, return: :index)
      |> Enum.map(&card_span(&1, text))

    Pattern.from_matches(text, matches,
      entity: :credit_card,
      source_entity: "CREDIT_CARD",
      recognizer: :credit_card,
      pattern: :card_number,
      score: 0.9,
      explain: Keyword.get(opts, :explain, false),
      include_text: Keyword.get(opts, :include_text, true),
      allow_list: Keyword.get(opts, :allow_list),
      validate: &validate/1
    )
    |> Enum.filter(&plausible?(&1, text))
  end

  # A separate number (e.g. a quantity or a security code) can make a
  # compact PAN look like one invalid grouped number. Only retry whole
  # space-delimited tokens, never a substring of an uninterrupted digit run.
  defp card_span([{start, size}] = match, text) do
    value = binary_part(text, start, size)

    with true <- String.contains?(value, " "),
         [{offset, length}] <- Regex.run(~r/(?<!\S)[0-9]{12,19}(?!\S)/, value, return: :index),
         false <- CreditCard.valid?(value) do
      [{start + offset, length}]
    else
      _ -> match
    end
  end

  defp validate(value) do
    if CreditCard.valid?(value) do
      {:ok, %{validator: :luhn, context_words: ["credit", "card", "visa", "payment"]}}
    else
      {:error, :invalid_card}
    end
  end

  # Twelve digits also occur in phone numbers and business identifiers.
  # Only use the immediately preceding field label or a known Maestro range.
  defp plausible?(%{byte_start: start, byte_end: stop}, text) do
    value = binary_part(text, start, stop - start)

    case CreditCard.digits(value) do
      <<_::binary-size(12)>> = digits -> short_card?(digits, text, start, stop)
      _ -> true
    end
  end

  defp short_card?(digits, text, start, stop) do
    length = min(start, 48)
    prefix = binary_part(text, start - length, length)
    label = field_label(prefix)

    not Regex.match?(~r/[a-zA-Z_+]\z/, prefix) and
      (stop == byte_size(text) or not identifier_char?(:binary.at(text, stop))) and
      label not in @other_labels and not Regex.match?(~r/\A([0-9])\1+\z/, digits) and
      (maestro_prefix?(digits) or label in @card_labels)
  end

  defp field_label(prefix) do
    case Regex.run(@field, prefix) do
      [_, label] -> String.downcase(label, :ascii)
      nil -> nil
    end
  end

  defp identifier_char?(ch), do: ch in ?a..?z or ch in ?A..?Z or ch == ?_

  # https://design.visa.com/patterns/card-input/
  defp maestro_prefix?(<<"50", _::binary>>), do: true
  defp maestro_prefix?(<<?5, second, _::binary>>) when second in ?6..?8, do: true
  defp maestro_prefix?(<<?6, _::binary>>), do: true
  defp maestro_prefix?(_), do: false
end
