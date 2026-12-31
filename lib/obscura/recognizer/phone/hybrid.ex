defmodule Obscura.Recognizer.Phone.Hybrid do
  @moduledoc false

  alias Obscura.Recognizer.Pattern
  alias Obscura.Recognizer.Phone.ExPhoneNumberValidator
  alias Obscura.Recognizer.Phone.Formats
  alias Obscura.Recognizer.SpanHelpers
  alias Obscura.Validator.CreditCard

  # Scan one bounded run at a time. Never join lines, take a prefix of
  # a longer number, or include arbitrary labels in the validator's input.
  @candidate ~r"""
  (?<![\w+.(\-])
  ((?:\+?[0-9]|\()[0-9().\x20\-]{5,32}[0-9])
  (?:[ \t]*(?:ext\.?|extension|x)[ \t]*[0-9]{1,7})?
  (?!\w|[.:-][0-9]|[ ][0-9])
  """iux

  @layout ~r"""
  \A\+?(?:(?:[0-9]{1,4}[ .-]?)?\([0-9]{1,5}\)[ ]?)?
  [0-9]++(?:[ .-][0-9]++){0,6}\z
  """x
  @other_format ~r"""
  \A(?:
    [0-9]{4}[ .-][0-9]{1,2}[ .-][0-9]{1,2}
    | [0-9]{1,2}[ .-][0-9]{1,2}[ .-][0-9]{2,4}
    | [0-9]{1,3}(?:\.[0-9]{1,3}){3}
    | [0-9]{3}[ .-][0-9]{2}[ .-][0-9]{4}
    | [0-9]{5}-[0-9]{4}
    | (?:19|20)[0-9]{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12][0-9]|3[01])
    | [0-9]{4}(?:19|20)[0-9]{2}
  )\z
  """x

  # A leading zero alone is weak evidence: dates, IDs and account
  # numbers can also parse successfully in one of the configured regions.
  @dialing ~r/\A(?:\+|\(|1[ -](?:\(|[0-9]{3}[ -][0-9]{3}[ -][0-9]{4}\b))/
  @other_label ~r/\b(?:account|order|invoice|reference|tracking|id|zip|ssn|pin|version|date|dob|ip)(?:[ ]+(?:number|id))?[ \t:=#-]*\z/i
  @contact ~r/\b(?:contact|reach|text|whatsapp|dial|ring|landline)(?:[ ]+(?:me|us|number))?(?:[ ]+(?:at|on|is))?[ \t:=#-]*\z/i

  def candidate, do: @candidate

  def extend(text, matches, opts, runs) do
    # Both lists are ordered by offset. Drop earlier hits as we scan.
    {candidates, _} =
      Enum.flat_map_reduce(runs, matches, fn [{start, size}, {_, main_size}] = candidate,
                                             remaining ->
        remaining = Enum.drop_while(remaining, &(&1.end <= start))
        keep? = eligible?(text, start, start + size, main_size, remaining)
        {if(keep?, do: [candidate], else: []), remaining}
      end)

    case candidates do
      [] ->
        matches

      _ ->
        regional =
          Pattern.from_matches(text, candidates,
            entity: :phone,
            source_entity: "PHONE_NUMBER",
            recognizer: :phone,
            pattern: :regional_phone,
            score: 0.8,
            include_text: Keyword.get(opts, :include_text, true),
            allow_list: Keyword.get(opts, :allow_list),
            explain: Keyword.get(opts, :explain, false),
            validate: &validate(&1, opts)
          )

        if regional == [], do: matches, else: SpanHelpers.prefer_longest(matches ++ regional)
    end
  end

  defp eligible?(text, start, stop, main_size, matches) do
    main = binary_part(text, start, main_size)

    # Reject dates and structured IDs before inspecting either context window.
    main_size >= 8 and not Regex.match?(@other_format, main) and
      compatible?(matches, text, start, stop) and phone_context?(text, start, stop)
  end

  defp phone_context?(text, start, stop) do
    value = binary_part(text, start, stop - start)
    prefix = binary_part(text, max(0, start - 64), min(start, 64))

    (Regex.match?(@dialing, value) or Regex.match?(@contact, prefix) or
       Formats.context?(text, %{byte_start: start, byte_end: stop})) and
      not Regex.match?(@other_label, prefix)
  end

  # Only extend a single existing span; two numbers must never become
  # one callback argument. Keep exact matches on the inexpensive path.
  defp compatible?(matches, text, start, stop) do
    case Enum.take_while(matches, &(&1.start < stop)) do
      [] ->
        true

      [m] when start <= m.start and stop >= m.end and (start < m.start or stop > m.end) ->
        prefix = binary_part(text, start, m.start - start)
        suffix = binary_part(text, m.end, stop - m.end)

        Regex.match?(~r/\A(?:\+[0-9]{0,3}[ .-]?|1[ -]|\([0-9]{1,5}\)[ ]?)?\z/, prefix) and
          Formats.without_extension(suffix) == ""

      _ ->
        false
    end
  end

  defp validate(value, opts) do
    main = Formats.without_extension(value)
    digits = String.replace(main, ~r/[^0-9]/, "")

    with true <- byte_size(digits) in 8..15,
         true <- Regex.match?(@layout, main),
         false <- CreditCard.valid?(main),
         false <- Formats.sequential_digits?(digits),
         false <- Regex.match?(~r/\A([0-9])\1+\z/, digits) do
      ExPhoneNumberValidator.validate_hybrid(value, digits, opts)
    else
      _ -> {:error, :invalid_phone_number}
    end
  end
end
