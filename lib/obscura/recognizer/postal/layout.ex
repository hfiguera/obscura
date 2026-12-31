defmodule Obscura.Recognizer.Postal.Layout do
  @moduledoc false

  alias Obscura.Internal.CoverageSpan
  alias Obscura.Recognizer.Postal.Components

  @street Components.street_pattern()
  @unit Components.unit_pattern()
  @name Components.name_pattern()
  @city Components.city_pattern()
  @identifier ~r/\b(?:id|order|invoice|ref|reference|account|customer|passport|pin|otp|code|phone|ticket|password|passcode|token|ssn)[ \t]{0,8}[:=#]?[ \t]{0,8}\z/i
  @us Components.state_pattern()
  @ca "(?:AB|BC|MB|NB|NL|NS|NT|NU|ON|PE|QC|SK|YT)"
  @zip ~S"[0-9]{5}(?:-[0-9]{4})?"
  @canadian ~S"[ABCEGHJKLMNPRSTVXY][0-9][ABCEGHJKLMNPRSTVWXYZ]\h?[0-9][ABCEGHJKLMNPRSTVWXYZ][0-9]"
  @british ~S"[A-Z]{1,2}[0-9][A-Z0-9]?\h[0-9][A-Z]{2}"
  @postcode "(?:#{@zip}|#{@canadian}|#{@british})"
  @sep ~S"(?:,\h{0,8}|\h{0,4}\R\h{0,8})"
  @stop ~S"(?=\h{0,8}(?:\z|\R|[,;|；｜!?]|\.(?=\s|\z)))"
  @house ~S"[0-9]{1,6}\h{1,4}"
  # Branch reset keeps the same two offsets for either region and postcode pair.
  @region "(?:,\\h{0,4}|\\h{1,4})(?|(#{@us})\\h{1,4}(#{@zip})|(#{@ca})\\h{1,4}(#{@canadian}))"
  @address ~r/(?:\A|[\r\n;|])[ \t]{0,12}(?:(?:shipping|billing|home|mailing|street|postal)[ \t])?address[ \t]{0,4}[:=][ \t]{0,8}\z/i
  @other ~r/\b(?:unknown|none|null|unavailable|not\s+available|redacted|apt|apartment|suite|unit|floor|room|level|building|wing|bloc|password|passcode|pin|account|access|security|secret|code|ssn|passport|phone|email|otp|id|token|key|lockbox|reference|customer|order|user)\b/iu

  # Unknown street suffixes require a field label. Capture each component
  # independently, including regions separated by multibyte whitespace.
  @record ~r"""
  (?<![\p{L}\d_./\#-])(#{@house}(?:#{@street}|(#{@name})))\.?
  (?:(?:#{@sep}|\h{1,4})(#{@unit}))?(#{@sep})
  (?: (#{@zip})\h{1,4}(#{@city}) |
      (#{@city})(?:#{@region}|\h{1,4}(#{@postcode}))? )
  #{@stop}
  """ux
  @parts Enum.to_list(1..10)

  # Require a key at a record boundary and consume the entire field.
  @keys ~w(city town county province state country birthplace hometown destination location)
  @key "(?i:#{Enum.join(@keys, "|")})"
  @endings Enum.map_join(Enum.uniq_by(["code" | @keys], &String.last/1), &String.last/1)
  @marker ~r/(?i:[#{@endings}])\h{0,4}[:=：]/u
  @word ~S"[\p{L}][\p{L}\p{M}'’-]{0,39}"
  @value "(?!\\p{Ll})#{@word}(?:\\h{1,4}#{@word}){0,4}"
  @fields ~r"""
  (?:^|[;|；｜,])\h{0,12}
  (?: #{@key}\h{0,4}[:=：]\h{0,8}(#{@value}) |
      (?i:postal\h?code|postcode|zip\hcode)\h{0,4}[:=：]\h{0,8}(#{@postcode}) )
  #{@stop}
  """mux

  def scan(text, inline) do
    # Only numbered streets can start a record. A field must have a key ending
    # immediately before a delimiter or a short run of horizontal whitespace.
    records =
      if Regex.match?(~r/[0-9]\h{1,4}[\p{Lu}0-9]/u, text) do
        Regex.scan(@record, text, return: :index, capture: @parts)
        |> Enum.reduce({[], []}, &record(&1, &2, text, inline))
      else
        {[], []}
      end

    if Regex.match?(~r/[:=：]/u, text) and Regex.match?(@marker, text) do
      Regex.scan(@fields, text, return: :index, capture: :all_but_first)
      |> Enum.reduce(records, &field(&1, &2, text))
    else
      records
    end
  end

  # Never reopen a field the inline parser already owns or protects.
  defp record(parts, {streets, places} = records, text, inline) do
    [{pos, _} = street, unknown, unit, gap, pre, after_code, city, region, code, post] = parts

    cond do
      Enum.any?(inline, &match?(%{building: {^pos, _}}, &1)) ->
        records

      unknown != {-1, 0} and not prefix?(text, pos, @address) ->
        records

      prefix?(text, pos, @identifier) ->
        records

      Enum.any?([street, city, after_code], &other?(text, &1)) ->
        records

      # A name alone on the next line might be the next recipient.
      :binary.at(text, elem(gap, 0)) != ?, and
          Enum.all?([pre, code, post], &(&1 == {-1, 0})) ->
        records

      true ->
        {[street, unit, pre, code, post | streets], [after_code, city, region | places]}
    end
  end

  defp prefix?(text, pos, pattern) do
    offset = max(0, pos - 64)
    Regex.match?(pattern, binary_part(text, offset, pos - offset))
  end

  defp field([_, postcode], {streets, places}, _), do: {[postcode | streets], places}

  defp field([span], {streets, places} = records, text) do
    if other?(text, span), do: records, else: {streets, [span | places]}
  end

  defp other?(_, {-1, 0}), do: false
  defp other?(text, {pos, size}), do: Regex.match?(@other, binary_part(text, pos, size))

  # The model supplies the locality. Keep the adjacent postal evidence
  # coverage-only, even when the caller requests materialized match text.
  @left ~r/(?:\A|[\s:=(])([0-9]{1,6}[ \t]{1,4}[^,\r\n;|:=]{1,120}),[ \t]{0,4}(?:[0-9]{5}[ \t]{1,4})?\z/
  @road "(?:#{@street}|#{@name}\\h{1,4}(?i:close|grove|mount|mews|rise|row))\\.?"
  @thoroughfare ~r/\A#{@house}#{@road}\z/u
  @road_name ~r/\A#{@road}\z/u
  @number ~r/(?:\A|[\s:=(])([0-9]{1,6}[ \t]{1,4})\z/
  @right ~r/\G(?:#{@region}|\h{1,4}(?:#{@canadian}|#{@british}))#{@stop}/u
  @locality ~r/\A#{@name}\z/u

  def protect(%{entity: :location, byte_start: first, byte_end: last} = result, text)
      when last - first <= 160 do
    value = binary_part(text, first, last - first)

    if Regex.match?(@locality, value) and not Regex.match?(@other, value) do
      coverage = protect_left(text, first, value, result.coverage)

      case Regex.run(@right, text, offset: last, return: :index, capture: :first) do
        [{^last, size}] -> %{result | coverage: [CoverageSpan.new(last, last + size) | coverage]}
        nil -> %{result | coverage: coverage}
      end
    else
      result
    end
  end

  def protect(result, _), do: result

  # The prefix can start mid-codepoint. The byte pattern requires an
  # ASCII house number and comma before the Unicode grammar is applied.
  defp protect_left(text, first, value, coverage) do
    offset = max(0, first - 160)
    prefix = binary_part(text, offset, first - offset)

    street? = String.contains?(value, " ") and Regex.match?(@road_name, value)
    pattern = if street?, do: @number, else: @left

    with [_, {pos, size}] <- Regex.run(pattern, prefix, return: :index),
         true <- pos > 0 or offset == 0,
         street = binary_part(prefix, pos, size),
         false <- prefix?(text, offset + pos, @identifier),
         true <- street? or Regex.match?(@thoroughfare, street),
         false <- Regex.match?(@other, street) do
      [CoverageSpan.new(offset + pos, first) | coverage]
    else
      _ -> coverage
    end
  end
end
