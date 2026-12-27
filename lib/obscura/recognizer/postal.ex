defmodule Obscura.Recognizer.Postal do
  @moduledoc false

  # All cursors and returned ranges are absolute, half-open source bytes.
  # Parse a street, an optional unit and one locality. Overflow remains
  # ambiguous, never a reason to extend the parsed field.
  @max_line 2048
  @max_cells 24
  @max_gap 256
  @independent ~S"birthplace|hometown|destination|where|contact|name|patient|passport|email|phone|dob|ssn|card|country"
  # A comma can introduce either a unit or an independent field. Unknown
  # numeric unit labels before a city retain the conservative unit policy.
  @field_key ~S"(?!(?:apt|suite|ste|unit|fl|bldg|box|city|zip|code)\b)[\p{L}_-]{1,48}\h*[:=](?!\h*#?\d+\h*,)"
  @separators "|;｜；"

  # Preserve end-of-input matching for ordinary inline addresses. A
  # delimited record may also end at a line break before unrelated text.
  @inline_address ~r/address:\s*(\d+)\s+(?=[^\r\n]*(?:[#{@separators}]|,\h*(?:\R|[\p{L}_-]+\h*[:=])|\R?\z))([^\r\n]+?)\s*,\s*([^\r\n,]+)(?=[\r\n]|\z)/iu
  # A hard boundary ends every field. With weaker punctuation require
  # evidence of another key or identifier before cutting a street.
  @field_start ~S"(?:passport|account|ref|id|patient|contact|phone)\b|(?:postal|gate)\h+code\b|[a-z]{1,3}\d{6,}\b"
  @other_field "(?:#{@independent})\\h*[:=：#]|#{@field_key}|#{@field_start}"
  @delimiter ~r/[#{@separators}]|(?:,|(?<=\S)\h|[\/—–•])(?=\h*(?:#{@other_field}))/iu
  @location_field ~r/[#{@separators},]\h*(?:birthplace|country|destination)\h*[:=]\h*/iu
  @boundary ~r/[#{@separators},\r\n\t\/—–•]|\h{2,}|\h+(?=(?:#{@other_field})|unit\b|(?:[-(]\h*)?zip(?:\h+code)?\h*[:=])/iu
  @location_value ~r/\A[\p{L}][\p{L}\p{M}.'’ -]*(?:\h\d{5}(?:-\d{4})?\.?)?\z/u
  @number ~r/\A\d+\h*\z/u
  @street ~r/\A\d+\s++(?![\p{L}_-]+\h*[:=])[^\r\n,#{@separators}]{1,180}?\b(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|ct)\b\.?/iu
  @unit_key ~S"(?:apt|suite|ste|unit|fl|bldg|p\.?o\.?\h+box)(?=\b|\d)"
  @unit_hint ~r/\A(?:#{@unit_key}|#)/iu
  @unit ~r/\G(?:(#{@unit_key})\.?\h*(?:no\.?)?\h*[:=]?\h*#?|#)\h*(?:\([\p{L}\d-]+\)|[\p{L}\d-]+)/iu
  @separator ~r/\G(?:\h*,\s*|\h*\R\s*)/u
  @space ~r/\G\h+/u
  @city ~r/\Gcity\h*[:=]\h*/iu
  @place ~r/\G(?![\p{L}'’-]+\h*[:=])(?:(?i:st|mt|ft)\.\h+)?[\p{L}'’-]+(?:\h+(?!(?i:zip(?:\h+code)?)\h*[:=])[\p{Lu}][\p{L}'’-]*){0,5}/u
  @comma ~r/\G,\h*/u
  @zip ~r/\G\h+(?:(?:[-(]\h*)?zip(?:\h+code)?\h*[:=]\h*)?\d{5}(?:-\d{4})?\b\)?/iu
  @state_zip ~r/,\h*[a-z]{2}\h+\d{5}(?:-\d{4})?\b/iu
  @wrapped_locality ~r/\G[^,\r\n]{1,180},\s{0,#{@max_gap}}[a-z]{2}\s{1,#{@max_gap}}\d{5}(?:-\d{4})?\b/iu
  @label ~r/\A\h*(?:city|state|province|postal code|zip(?: code)?|#{@independent})\h*[:=]\h*/iu

  # Labeled and contact-card anchors provide the same street start.
  def parse(text, start) do
    line = street_line(text, line(text, start))

    case Regex.run(@street, line.value, return: :index) do
      [{0, size}] -> street(text, line, start + size)
      nil -> nil
    end
  end

  # A line containing only the house number may wrap once. Reuse the
  # same source slice for field parsing and subsequent byte offsets.
  defp street_line(text, line) do
    with false <- line.overflow,
         true <- Regex.match?(@number, line.value),
         %{overflow: false} = next <- following(text, line),
         size when size <= @max_line <- next.stop - line.start do
      %{line | value: binary_part(text, line.start, size), stop: next.stop}
    else
      _ -> line
    end
  end

  defp street(text, %{overflow: true} = line, stop),
    do: {stop, [{stop, line.stop} | remaining_lines(text, line)], true}

  defp street(text, line, _stop) do
    case split(line) do
      {_, [_ | _] = fields} ->
        # Preserve the existing inline prefix (including a known field
        # label) but exclude its value and all following fields.
        {stop, _} = hd(fields)
        {stop, fields ++ remaining_lines(text, line), true}

      {street, []} ->
        next = following(text, line)

        continuation(text, street, next)
    end
  end

  defp continuation(text, street, next) do
    cond do
      is_nil(next) ->
        {street.stop, [], false}

      not next.overflow and unit?(next.value) ->
        unit_line(text, next)

      Regex.match?(@unit_hint, next.value) ->
        # An unfamiliar unit layout implies coverage, never reader access.
        {street.stop, cells(next) ++ postal_tail(text, following(text, next)), false}

      true ->
        locality_line(text, street, next)
    end
  end

  # Cutting a mixed street line ends ownership, not the postal block.
  # Preserve an already implied continuation without granting raw access.
  defp remaining_lines(text, line) do
    next = following(text, line)

    cond do
      is_nil(next) ->
        []

      Regex.match?(@unit_hint, next.value) ->
        cells(next) ++ postal_tail(text, following(text, next))

      String.ends_with?(String.trim_trailing(line.value), ",") ->
        cells(next)

      true ->
        postal_tail(text, next)
    end
  end

  defp unit_line(text, line) do
    {unit, fields} = split(line)
    next = following(text, line)

    stop = advance(unit.value, 0, @unit)
    rest = binary_part(unit.value, stop, byte_size(unit.value) - stop) |> String.trim()

    cond do
      rest not in ["", ","] and not inline_city?(rest) ->
        last = unit.start + stop
        {last, [{last, unit.stop} | fields] ++ postal_tail(text, next), true}

      fields != [] ->
        {unit.stop, fields ++ postal_tail(text, next), false}

      true ->
        locality_line(text, unit, next)
    end
  end

  defp inline_city?("," <> value), do: complete_locality?(String.trim_leading(value))
  defp inline_city?(_), do: false

  # Wrapped regions and ZIPs imply protection, without extending a
  # reader across line boundaries. Match on the original byte offsets.
  defp postal_tail(_, nil), do: []

  defp postal_tail(text, line) do
    if Regex.match?(@state_zip, line.value) do
      [{line.start, line.stop}]
    else
      case Regex.run(@wrapped_locality, text, offset: line.start, return: :index) do
        [{start, size}] -> [{start, start + size}]
        nil -> []
      end
    end
  end

  defp locality_line(_, prev, nil), do: {prev.stop, [], false}

  defp locality_line(text, prev, line) do
    tail = postal_tail(text, line)

    cond do
      match?([{_, stop}] when stop > line.stop, tail) ->
        {prev.stop, tail, false}

      String.ends_with?(String.trim_trailing(prev.value), ",") or tail != [] ->
        {city, fields} = split(line)

        if not line.overflow and complete_locality?(city.value) do
          {city.stop, fields ++ postal_tail_if_split(text, line, fields), false}
        else
          {prev.stop, cells(line), false}
        end

      true ->
        {prev.stop, [], false}
    end
  end

  defp postal_tail_if_split(_, _, []), do: []
  defp postal_tail_if_split(text, line, _), do: postal_tail(text, following(text, line))

  # Both recognizers consume the same record. A match for coverage
  # does not authorize a reader for a guessed city or a subsequent field.
  def inline_records(text) do
    for [_, {pos, size} = building, street, city] <-
          Regex.scan(@inline_address, text, return: :index) do
      {owned, fields, partial, location} = inline(text, pos + size, street, city)
      %{building: building, street: owned, coverage: fields, partial?: partial, city: location}
    end
  end

  def locations(text) do
    for [{pos, size}] <- Regex.scan(@location_field, text, return: :index),
        location = location_range(line(text, pos + size), 0),
        do: location
  end

  def boundary?(value), do: Regex.match?(@boundary, value)

  defp location_range(%{overflow: true}, _), do: nil

  defp location_range(line, offset) do
    value = binary_part(line.value, offset, byte_size(line.value) - offset)
    name = Regex.split(@boundary, value, parts: 2) |> hd() |> String.trim_trailing()

    if Regex.match?(@location_value, name), do: {line.start + offset, byte_size(name)}
  end

  defp inline(text, number_end, {start, size} = street, {city, length}) do
    stop = city + length
    value = binary_part(text, start, min(size, @max_line)) |> valid_prefix()

    # A later comma may put independent fields inside the street capture.
    # Only the prefix belongs to the reader. Cover the remainder through
    # the locality even when neither part can be classified further.
    # Keep the comma in view when distinguishing numbered units from keys.
    case delimiter(value <> ",") do
      {pos, _} ->
        head = binary_part(value, 0, pos) |> String.trim_trailing()
        owned = if head != "", do: {start, byte_size(head)}
        {owned, [{number_end, start}, {start + byte_size(head), stop}], true, nil}

      :nomatch when size > @max_line ->
        {nil, [{number_end, stop}], true, nil}

      :nomatch ->
        inline_tail(text, number_end, street, city)
    end
  end

  defp inline_tail(text, number_end, {start, size} = street, city) do
    last = start + size
    tail = line(text, city)
    gap = binary_part(text, last, city - last)

    offset = advance(tail.value, 0, @city)
    location = location_range(tail, offset)

    cond do
      String.contains?(gap, ["\r", "\n"]) ->
        {street, cells(tail), false, location}

      location != {city + offset, byte_size(tail.value) - offset} ->
        {street, [{number_end, start}, {last, city} | cells(tail)], true, location}

      true ->
        {street, [], false, location}
    end
  end

  defp line(text, start) do
    stop =
      case :binary.match(text, ["\r", "\n"], scope: {start, byte_size(text) - start}) do
        {pos, _} -> pos
        :nomatch -> byte_size(text)
      end

    size = stop - start
    value = binary_part(text, start, min(@max_line, size))
    # Only the bounded preview can end in a partial code point.
    value = if size > @max_line, do: valid_prefix(value), else: value
    %{start: start, stop: stop, value: value, overflow: size > @max_line}
  end

  defp valid_prefix(value) do
    if String.valid?(value),
      do: value,
      else: valid_prefix(binary_part(value, 0, byte_size(value) - 1))
  end

  defp following(text, %{stop: stop}) do
    case Regex.run(~r/\G\R\s*+(?=\S)/u, text, offset: stop, return: :index) do
      [{_, size}] when size > @max_gap -> %{line(text, stop + size) | overflow: true}
      [{_, size}] -> line(text, stop + size)
      nil -> nil
    end
  end

  defp delimiter(value) do
    case Regex.run(@delimiter, value, return: :index) do
      [position] -> position
      nil -> :nomatch
    end
  end

  defp split(%{overflow: true} = line), do: {%{line | stop: line.start, value: ""}, cells(line)}

  defp split(line) do
    case delimiter(line.value) do
      :nomatch ->
        {line, []}

      {pos, width} ->
        head = binary_part(line.value, 0, pos) |> String.trim_trailing()
        stop = line.start + byte_size(head)
        fields = scan(line, pos + width, stop, @max_cells, [])
        {%{line | value: head, stop: stop}, fields}
    end
  end

  defp cells(%{overflow: true} = line), do: [{line.start, line.stop}]
  defp cells(line), do: scan(line, 0, line.start, @max_cells, [])

  defp scan(line, _, first, 0, acc), do: Enum.reverse([{first, line.stop} | acc])

  defp scan(line, pos, first, left, acc) do
    rest = binary_part(line.value, pos, byte_size(line.value) - pos)

    case delimiter(rest) do
      :nomatch ->
        Enum.reverse(cell(rest, line.start + pos, first, acc))

      {size, width} ->
        value = binary_part(rest, 0, size)
        acc = cell(value, line.start + pos, first, acc)
        scan(line, pos + size + width, line.start + pos + size, left - 1, acc)
    end
  end

  defp cell(value, start, first, acc) do
    stop = start + byte_size(String.trim_trailing(value))

    first =
      case Regex.run(@label, value, return: :index) do
        [{0, size}] -> start + size
        nil -> first
      end

    if first < stop, do: [{first, stop} | acc], else: acc
  end

  # Parse only the supplied bytes. This cannot infer a larger owner from
  # metadata or neighbouring fields.
  def parts(text, span) do
    offset = span.byte_start
    size = min(span.byte_end - offset, 3 * @max_line + 2 * @max_gap)
    value = binary_part(text, offset, size) |> valid_prefix()

    case Regex.run(@street, value, return: :index) do
      [{0, size}] ->
        {stop, label} = unit(value, size, offset)
        city = advance(value, stop, @separator)
        last = if city > stop, do: locality(value, city), else: city
        {offset + if(last > city, do: last, else: stop), label}

      nil ->
        {offset, nil}
    end
  end

  defp unit?(value), do: Regex.match?(@unit, value)

  defp unit(value, stop, offset) do
    pos = max(advance(value, stop, @separator), advance(value, stop, @space))

    case Regex.run(@unit, value, offset: pos, return: :index) do
      [{_, size}, {at, len}] when at >= 0 -> {pos + size, {offset + at, offset + at + len}}
      [{_, size} | _] -> {pos + size, nil}
      nil -> {stop, nil}
    end
  end

  defp complete_locality?(value), do: value != "" and locality(value, 0) == byte_size(value)

  defp locality(value, pos) do
    start = advance(value, pos, @city)
    city = advance(value, start, @place)

    if city == start do
      pos
    else
      state = advance(value, city, @comma)
      region = if state > city, do: advance(value, state, @place), else: city
      advance(value, if(region > state, do: region, else: city), @zip)
    end
  end

  defp advance(value, offset, regex) do
    case Regex.run(regex, value, offset: offset, return: :index, capture: :first) do
      [{^offset, size}] -> offset + size
      nil -> offset
    end
  end
end
