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

  # A comma can introduce a greeting, instruction or contact instead of a city.
  # Keep these checks off street names and explicit place fields.
  @non_place ~r/\A(?:(?:mr|mrs|ms|dr|prof)\.?\h|(?:attn|attention|please|thanks|regards|sincerely|recipient|tel|fax)\b|(?:leave|deliver)\h+(?:at|to|with)\b)/iu
  @status ~r/\A(?:pending|active|inactive|enabled|disabled|online|offline|remote)\z/iu
  @placeholder ~r/\A(?:not\h+(?:provided|specified|applicable|known|disclosed)|see\h+above|unspecified|tbd)\z/iu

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
  # Both postcode and spaced postal/ZIP code keys include "code".
  @field_cues ["code" | @keys]
  @field_rules Enum.map(@field_cues, &{&1, :field})
  @word ~S"[\p{L}][\p{L}\p{M}'’-]{0,39}"
  @value "(?!\\p{Ll})#{@word}(?:\\h{1,4}#{@word}){0,4}"
  @fields ~r"""
  (?:^|[;|；｜,])\h{0,12}
  (?: (#{@key})\h{0,4}[:=：]\h{0,8}(#{@value}) |
      (?i:postal\h?code|postcode|zip\hcode)\h{0,4}[:=：]\h{0,8}(#{@postcode}) )
  #{@stop}
  """mux

  def field_rules, do: @field_rules
  def location_key_pattern, do: @key

  def scan(text, inline, cues) do
    records =
      if is_map_key(cues, :numbered) and (is_map_key(cues, :comma) or is_map_key(cues, :break)) do
        Regex.scan(@record, text, return: :index, capture: @parts)
        |> Enum.reduce({[], []}, &record(&1, &2, text, inline))
      else
        {[], []}
      end

    if Enum.any?(@field_cues, &is_map_key(cues, &1)) and Regex.match?(~r/[:=：]/u, text) do
      Regex.scan(@fields, text, return: :index, capture: :all_but_first)
      |> Enum.reduce(records, &field(&1, &2, text))
    else
      records
    end
  end

  # Never reopen a field the inline parser already owns or protects.
  defp record(parts, {streets, places} = records, text, inline) do
    [{pos, _} = street, unknown, unit, gap, pre, after_code, city, region, code, post] = parts

    place = Enum.find([city, after_code], &(&1 != {-1, 0}))
    unqualified? = Enum.all?([pre, code, post], &(&1 == {-1, 0}))

    cond do
      Enum.any?(inline, &match?(%{building: {^pos, _}}, &1)) ->
        records

      invalid_street?(text, street, unknown) or other?(text, place) ->
        records

      # A name alone on the next line might be the next recipient.
      unqualified? and :binary.at(text, elem(gap, 0)) != ?, ->
        records

      unqualified? and ambiguous?(text, place) ->
        # A conventional street is still strong evidence on its own.
        keep_street(records, street, unit, unknown)

      true ->
        {[street, unit, pre, code, post | streets], [place, region | places]}
    end
  end

  defp invalid_street?(text, {pos, _} = street, unknown) do
    (unknown != {-1, 0} and not prefix?(text, pos, @address)) or
      prefix?(text, pos, @identifier) or other?(text, street)
  end

  defp keep_street({streets, places}, street, unit, {-1, 0}),
    do: {[street, unit | streets], places}

  defp keep_street(records, _, _, _), do: records

  defp ambiguous?(text, {pos, size}) do
    value = binary_part(text, pos, size)
    Regex.match?(@non_place, value) or Regex.match?(@placeholder, value)
  end

  defp prefix?(text, pos, pattern) do
    offset = max(0, pos - 64)
    Regex.match?(pattern, binary_part(text, offset, pos - offset))
  end

  defp field([_, _, postcode], {streets, places}, _), do: {[postcode | streets], places}

  defp field([{start, length}, {pos, size} = span], {streets, places} = records, text) do
    value = binary_part(text, pos, size)
    key = binary_part(text, start, length)
    status? = Regex.match?(~r/\A(?:state|location)\z/iu, key) and Regex.match?(@status, value)

    if status? or other?(text, span) or Regex.match?(@placeholder, value),
      do: records,
      else: {streets, [span | places]}
  end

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

  # A facility prediction can cover a street, with or without its
  # house number. Neither form authorizes a location reader.
  @street_head ~r/\A#{@house}#{@road}\b/u
  @road_head ~r/\A#{@road}\b/u
  @numbered_component ~r/\A#{@house}[^,;|｜；\r\n]+(?=[,;|｜；])/u

  def numbered_street?(%{byte_start: first, byte_end: last}, text, address) do
    value = binary_part(text, first, last - first)
    offset = max(0, first - 12)

    numbered_component?(first, text, address) or Regex.match?(@street_head, value) or
      (Regex.match?(@number, binary_part(text, offset, first - offset)) and
         Regex.match?(@road_head, value))
  end

  # Inside an address the leading numbered component is ambiguous even
  # when the street suffix is unfamiliar or written in another script.
  defp numbered_component?(_, _, nil), do: false

  defp numbered_component?(first, text, address) do
    value = binary_part(text, address.first, address.last - address.first)

    case Regex.run(@numbered_component, value, return: :index) do
      [{0, size}] -> first < address.first + size
      nil -> false
    end
  end

  def protect(%{entity: :location, byte_start: first, byte_end: last} = result, text)
      when last - first <= 160 do
    left? = left_candidate?(text, first, 4)

    # The shortest suffix is a space and a six-character postal code.
    right? =
      byte_size(text) - last >= 7 and
        (:binary.at(text, last) in [9, 32, ?,] or :binary.at(text, last) >= 128)

    value = binary_part(text, first, last - first)

    if (left? or right?) and Regex.match?(@locality, value) and not Regex.match?(@other, value) do
      coverage =
        if left?, do: protect_left(text, first, value, result.coverage), else: result.coverage

      coverage = if right?, do: protect_right(text, last, coverage), else: coverage
      %{result | coverage: coverage}
    else
      result
    end
  end

  def protect(result, _), do: result

  # Both left grammars end in a comma or digit and at most four spaces.
  defp left_candidate?(_, 0, _), do: false

  defp left_candidate?(text, pos, remaining) do
    case :binary.at(text, pos - 1) do
      c when c in [9, 32] and remaining > 0 -> left_candidate?(text, pos - 1, remaining - 1)
      c -> c == ?, or c in ?0..?9
    end
  end

  defp protect_right(text, last, coverage) do
    case Regex.run(@right, text, offset: last, return: :index, capture: :first) do
      [{^last, size}] -> [CoverageSpan.new(last, last + size) | coverage]
      nil -> coverage
    end
  end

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
