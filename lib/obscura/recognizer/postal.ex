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
  @credential ~S"(?:pin(?=\h*(?:[:=：#]|\d|is\b))|passcode|password|otp|(?:security|verification|access|entry|auth|one[- ]time|confirmation|delivery)\h+(?:code|pin))\b"
  @personal_key ~S"(?:(?:mother['’]s\h+)?(?:full|first|last|middle|maiden|given|family|legal)\h+name|(?:secret|recovery|seed|pass)\h+phrase|(?:booking|confirmation|reference|reservation)\h+(?:number|code|pin)|name)\b"
  @other_field "(?:#{@independent})\\h*[:=：#]|#{@field_key}|#{@field_start}|(?:-\\h+)?(?:#{@credential}|#{@personal_key})"
  @delimiter ~r/[#{@separators}]|(?:,|(?<=\S)\h|[\/—–•])(?=\h*(?:#{@other_field}))/iu
  @capture_boundary ~r/#{@delimiter.source}|\R(?=\h*(?:#{@other_field}))/iu
  @location_field ~r/[#{@separators},]\h*(?:birthplace|country|destination)\h*[:=]\h*/iu
  @boundary ~r/[#{@separators},\r\n\t\/—–•]|\h{2,}|\h+(?=[(\[]|-\h|(?:#{@other_field})|unit\b|(?:[-(]\h*)?zip(?:\h+code)?\h*[:=])/iu
  # Require a place-shaped value before permitting a raw read. An
  # unbounded sequence of words can contain an entire adjacent record.
  @place_word ~S"[\p{L}][\p{L}\p{M}.'’-]*"
  @place_name "#{@place_word}(?:\\h+#{@place_word})?"
  @location_value ~r/\A#{@place_name}(?:\h+(?:city|islands|county|district|bay)|\h+(?:de|del|du|la|nad|of|upon)\h+#{@place_word})?\z/iu
  @district ~r/\A#{@place_name}(?:\h+#{@place_word})?\h+\d{1,2}\z/u
  @numeric_token ~r/\h+(?=[(\[]?[\p{L}-]*\d)/u
  @identifier ~r/\A(?:#{@other_field})/iu
  @adjacent_identifier ~r/\A\h*[#{@separators},\/—–•]\h*(?:#{@other_field})/iu
  @later_cell ~r/[#{@separators},\/—–•].*[#{@separators},\/—–•]|\R/u
  @us_zip ~r/\A\h\d{5}(?:-\d{4})?\.?\z/u
  @number ~r/\A\d+\h*\z/u
  @street_suffix ~S"(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|ct)"
  @street ~r/\A\d+\s++(?![\p{L}_-]+\h*[:=])[^\r\n,#{@separators}]{1,180}?\b#{@street_suffix}\b\.?/iu
  @street_name ~r/\A(?:\d+\h+)?[\p{L}\p{M}\d.'’ -]{1,180}\h+#{@street_suffix}\b\.?\z/iu
  @unit_key ~S"(?:apt|suite|ste|unit|fl|bldg|p\.?o\.?\h+box)(?=\b|\d)"
  # Coverage uses the postal layout independently of the strict unit
  # grammar used to grant a reader access to a unit value.
  @unit_label ~S"(?:apt|apartment|suite|ste|unit|flat|room|floor|fl|bldg)"
  @unit_hint ~r/\A(?:#{@unit_key}|#|#{@unit_label}\b|(?:apt|suite|ste|unit)[\p{L}\d-]{1,16}\b)/iu
  @pending_unit ~r/\A(?:#{@unit_label}\.?\h*(?:no\.?)?\h*[:=]?\h*#?|#)\h*\z/iu
  @adjacent ~r/\A(?:#{@other_field}|(?:#{@independent}|reference|postal code|zip)\b(?=\h|[:=：#]))/iu
  @postcode ~S"(?:[a-z]{1,2}\d[\da-z]{0,2}\h+[a-z\d]{3}|\d{4}\h+[a-z]{2}|\d{4,6}(?:-\d{4})?)"
  @postal_hint ~r/\A(?:#{@postcode}\h+\p{L}|[\p{L}.'’ -]+(?:,\h*[a-z]{2})?,?\h+#{@postcode}\b)/iu
  @postcode_first ~r/\G#{@postcode}\h+(?=\p{L})/iu
  @postcode_last ~r/\A#{@postcode}\.?\h*\z/iu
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
      [{0, size}] ->
        required = continuation_coverage(text, line, @max_cells)
        {stop, fields, partial} = street(text, line, start + size)
        {stop, fields ++ required, partial}

      nil ->
        nil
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

  defp street(_text, %{overflow: true} = line, stop),
    do: {stop, [{stop, line.stop}], true}

  defp street(text, line, _stop) do
    case split(line) do
      {_, [_ | _] = fields} ->
        # Preserve the existing inline prefix (including a known field
        # label) but exclude its value and all following fields.
        {stop, _} = hd(fields)
        {stop, fields, true}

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

      true ->
        locality_line(street, next)
    end
  end

  # Determine which source ranges must be covered before deciding
  # whether any operator may read them. A failed unit parse or a cut
  # street cannot end protection. Stop at the first unrelated line.
  defp continuation_coverage(_, _, 0), do: []

  defp continuation_coverage(text, prev, left) do
    next = following(text, prev)

    cond do
      is_nil(next) ->
        []

      continues?(prev, next) ->
        cells(next) ++ wrapped_tail(text, next) ++ continuation_coverage(text, next, left - 1)

      true ->
        wrapped_tail(text, next)
    end
  end

  defp continues?(prev, next) do
    String.ends_with?(String.trim_trailing(prev.value), ",") or
      Regex.match?(@pending_unit, prev.value) or Regex.match?(@unit_hint, next.value) or
      Regex.match?(@adjacent, next.value) or
      Regex.match?(@postal_hint, next.value) or Regex.match?(@state_zip, next.value)
  end

  defp unit_line(text, line) do
    {unit, fields} = split(line)
    next = following(text, line)

    stop = advance(unit.value, 0, @unit)
    rest = binary_part(unit.value, stop, byte_size(unit.value) - stop) |> String.trim()

    cond do
      rest not in ["", ","] and not inline_city?(rest) ->
        last = unit.start + stop
        {last, [{last, unit.stop} | fields], true}

      fields != [] ->
        {unit.stop, fields, false}

      true ->
        locality_line(unit, next)
    end
  end

  defp inline_city?("," <> value), do: complete_locality?(String.trim_leading(value))
  defp inline_city?(_), do: false

  # A wrapped state or ZIP extends protection without extending the
  # classified locality across lines.
  defp wrapped_tail(text, line) do
    case Regex.run(@wrapped_locality, text, offset: line.start, return: :index) do
      [{start, size}] when start + size > line.stop -> [{start, start + size}]
      _ -> []
    end
  end

  defp locality_line(prev, nil), do: {prev.stop, [], false}

  defp locality_line(prev, line) do
    {city, fields} = split(line)

    expected =
      String.ends_with?(String.trim_trailing(prev.value), ",") or
        Regex.match?(@state_zip, line.value)

    if expected and not line.overflow and complete_locality?(city.value) do
      {city.stop, fields, false}
    else
      {prev.stop, [], false}
    end
  end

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
        location = location_range(line(text, pos + size), 0, :field),
        do: location
  end

  def boundary?(value), do: Regex.match?(@boundary, value)

  # A model may start at the adjacent key or at its value. Inspect the
  # boundary in the source, even if the model omitted the key itself.
  def adjacent_identifier?(text, stop, %{byte_start: start, byte_end: last})
      when start >= stop and start - stop <= @max_gap do
    value = binary_part(text, stop, min(last - stop, @max_line)) |> valid_prefix()
    gap = binary_part(text, stop, start - stop)
    Regex.match?(@adjacent_identifier, value) and not Regex.match?(@later_cell, gap)
  end

  def adjacent_identifier?(_, _, _), do: false

  # A place name can be confidently read even when its postal suffix
  # cannot. Keep the field extent on the location itself so filtering out
  # street addresses never drops protection for the suffix.
  defp location_range(%{overflow: true} = line, offset, _) do
    unowned(line.start + offset, line.stop)
  end

  defp location_range(line, offset, kind) do
    value = binary_part(line.value, offset, byte_size(line.value) - offset)
    field = Regex.split(~r/[#{@separators},]/u, value, parts: 2) |> hd() |> String.trim_trailing()
    first = line.start + offset

    unless kind == :inline and Regex.match?(@identifier, field) do
      location(field, first, first + byte_size(field), kind)
    end
  end

  defp location(field, first, last, kind) do
    offset = advance(field, 0, @postcode_first)
    value = binary_part(field, offset, byte_size(field) - offset)
    prefix = Regex.split(@boundary, value, parts: 2) |> hd() |> String.trim_trailing()

    case location_name(prefix, kind) do
      nil -> unowned(first, last)
      name -> owned(first, last, first + offset, byte_size(name))
    end
  end

  defp owned(first, last, start, size) do
    coverage = for {a, b} <- [{first, start}, {start + size, last}], a < b, do: {a, b}
    %{span: {start, size}, coverage: coverage}
  end

  defp unowned(first, last) when first < last,
    do: %{span: {first, last - first}, coverage: [{first, last}], mixed: true}

  defp unowned(_, _), do: nil

  # Legacy templates also capture free-form text. Constrain them before
  # materializing results so every consumer sees the same owned bytes.
  def capture(text, {start, size}, entity) do
    value = binary_part(text, start, size)

    cond do
      size > @max_line -> unowned(start, start + size)
      entity == :location -> location(value, start, start + size, :legacy)
      Regex.match?(@identifier, value) -> unowned(start, start + size)
      true -> street_capture(value, start, start + size)
    end
  end

  defp street_capture(value, start, last) do
    head = Regex.split(@capture_boundary, value, parts: 2) |> hd() |> String.trim_trailing()

    # A template provides a coverage interval, not proof that the entire
    # free-form answer is a street. Only expose a verified component.
    if Regex.match?(@number, head) or Regex.match?(@street_name, head) or
         (head != "" and advance(head, 0, @unit) == byte_size(head)) do
      owned(start, last, start, byte_size(head))
    else
      unowned(start, last)
    end
  end

  defp location_name(value, kind) do
    name = Regex.split(@numeric_token, value, parts: 2) |> hd()
    suffix = binary_part(value, byte_size(name), byte_size(value) - byte_size(name))

    cond do
      Regex.match?(@identifier, value) -> nil
      kind == :legacy and Regex.match?(@district, value) -> value
      not Regex.match?(@location_value, name) -> nil
      kind == :inline and Regex.match?(@us_zip, suffix) -> value
      true -> name
    end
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

  # The inline expression captures the last comma cell. A standalone
  # postcode belongs with the locality, even under a location-only filter.
  defp inline_tail(text, number_end, {start, size} = street, city) do
    tail = line(text, city)

    with true <- Regex.match?(@postcode_last, tail.value),
         {pos, _} <- :binary.match(text, ",", scope: {start, size}),
         true <- pos > start,
         place <- advance(text, pos, @comma),
         true <- place < start + size,
         %{} = location <- location_range(line(text, place), 0, :inline) do
      location = %{location | coverage: [{place, tail.stop} | location.coverage]}
      {{start, pos - start}, [{number_end, start}, {pos, tail.stop}], true, location}
    else
      _ -> inline_fields(text, number_end, street, city, tail)
    end
  end

  defp inline_fields(text, number_end, {start, size} = street, city, tail) do
    last = start + size
    gap = binary_part(text, last, city - last)

    offset = advance(tail.value, 0, @city)
    location = location_range(tail, offset, :inline)

    cond do
      String.contains?(gap, ["\r", "\n"]) ->
        {street, cells(tail), false, location}

      is_nil(location) or location.span != {city + offset, byte_size(tail.value) - offset} ->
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
