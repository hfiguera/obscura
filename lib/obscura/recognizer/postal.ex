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
  @inline_address ~r/address:\s*(\d+)\s+(?=[^\r\n]*(?:[#{@separators}]|,\h*(?:\R|[\p{L}_-]+\h*[:=])|\r(?!\n)|\R\s*+\z|\z))([^\r\n]+?)\s*,\s*([^\r\n,]+)(?=[\r\n]|\z)/iu
  # A hard boundary ends every field. With weaker punctuation require
  # evidence of another key or identifier before cutting a street.
  @field_start ~S"(?:passport|account|ref|id|patient|contact|phone)\b|postal\h+code\b|[a-z]{1,3}\d{6,}\b"
  @credential ~S"(?:pin(?=\h*(?:[:=：#]|\d|is\b))|passcode|password|username|otp|lock\h*box|key\h*(?:safe|pad)|(?!(?:zip|postal)\b)[\p{L}-]+\h+code|(?:access|entry|security|delivery|verification|auth|confirmation|one[- ]time)\h+pin)\b"
  @credential_tail ~r/\A[\h,;|\/—–•｜；-]*(?:#{@credential})/iu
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
  @separate_key ~r/\A(?:(?:#{@independent})\h*[:=：#]|#{@field_start}|#{@personal_key})/iu
  @state_postcode ~r/\A[a-z]{2}\h+\d{5}(?:-\d{4})?\b/iu
  @identifier ~r/\A(?:#{@other_field})/iu
  @adjacent_identifier ~r/\A\h*[#{@separators},\/—–•]\h*(?:#{@other_field})/iu
  @later_cell ~r/[#{@separators},\/—–•].*[#{@separators},\/—–•]|\R/u
  @us_zip ~r/\A\h\d{5}(?:-\d{4})?\.?\z/u
  @number ~r/\A\d+\h*\z/u
  @street_suffix ~S"(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|ct)"
  # A record anchor is evidence for coverage even if a separator or an
  # unfamiliar layout prevents assigning its contents to a reader.
  @street_record ~r/\A\d+(?:\s++|(?=[#{@separators}]))(?![\p{L}_-]+\h*[:=])[^\r\n,]+?\b#{@street_suffix}\b/iu
  @street ~r/\A\d+\s++(?![\p{L}_-]+\h*[:=])[^\r\n,#{@separators}]{1,180}?\b#{@street_suffix}\b\.?/iu
  @location_intro ~r/\A\h+(?:(?:i|he|she)\h+(?:grew up in|was born in)|shipping to|and my destination is|hometown\h*-|my previous address was in)\h+/iu
  @street_name ~r/\A(?:\d+\h+)?[\p{L}\p{M}\d.'’ -]{1,180}\h+#{@street_suffix}\b\.?\z/iu
  @person_name ~r/\A#{@place_word}(?:\s+#{@place_word}){0,3}\z/u
  # Two complete lines may be a compound surname or another field.
  # Without a known boundary neither interpretation authorizes a reader.
  @wrapped_pair ~r/\h+\S+\h*\R\s*\S+\h+\S/u
  @unit_key ~S"(?:apt|suite|ste|unit|fl|bldg|p\.?o\.?\h+box)(?=\b|\d)"
  # Coverage uses the postal layout independently of the strict unit
  # grammar used to grant a reader access to a unit value.
  @unit_label ~S"(?:apt|apartment|suite|ste|unit|flat|room|floor|fl|bldg)"
  @unit_field ~r/\A#{@unit_label}\b/iu
  @unit_hint ~r/\A(?:#{@unit_key}|#|#{@unit_label}\b|(?:apt|suite|ste|unit)[\p{L}\d-]{1,16}\b)/iu
  @pending_unit ~r/\A(?:#{@unit_label}\.?\h*(?:no\.?)?\h*[:=]?\h*#?|#)\h*\z/iu
  @adjacent ~r/\A(?:#{@other_field}|(?:#{@independent}|reference|postal code|zip)\b(?=\h|[:=：#]))/iu
  @international ~S"(?:[a-z]{1,2}\d[\da-z]{0,2}\h+[a-z\d]{3}|\d{4}\h+[a-z]{2})"
  @postcode "(?:#{@international}|\\d{4,6}(?:-\\d{4})?)"
  @international_last ~r/\A#{@international}\.?\z/iu
  @international_city ~r/\A,\h*#{@place_name}\h+\(?#{@international}\)?\h*\z/iu
  @postal_hint ~r/\A(?:#{@postcode}\h+\p{L}|[\p{L}.'’ -]+(?:,\h*[a-z]{2})?,?\h+#{@postcode}\b)/iu
  @postcode_first ~r/\G#{@postcode}\h+(?=\p{L})/iu
  @postcode_last ~r/\A#{@postcode}\.?\h*\z/iu
  @unit ~r/\G(?:(#{@unit_key})\.?\h*(?:no\.?)?\h*[:=]?\h*#?|#)\h*(?:\([\p{L}\d-]+\)|[\p{L}\d-]+)/iu
  @separator ~r/\G(?:\h*,\s*|\h*\R\s*)/u
  @space ~r/\G\h+/u
  @city ~r/\G(?:city|location)\h*[:=]\h*/iu
  @place ~r/\G(?![\p{L}'’-]+\h*[:=])(?:(?i:st|mt|ft)\.\h+)?[\p{L}'’-]+(?:\h+(?!(?i:zip(?:\h+code)?)\h*[:=])[\p{Lu}][\p{L}'’-]*){0,5}/u
  @comma ~r/\G,\h*/u
  @zip ~r/\G\h+(?:(?:[-(]\h*)?zip(?:\h+code)?\h*[:=]\h*)?\d{5}(?:-\d{4})?\b\)?/iu
  @state_zip ~r/,\h*[a-z]{2}\h+\d{5}(?:-\d{4})?\b/iu
  @wrapped_locality ~r/\G[^,\r\n]{1,180},\s{0,#{@max_gap}}[a-z]{2}\s{1,#{@max_gap}}\d{5}(?:-\d{4})?\b/iu
  @label ~r/\A\h*(?:city|state|province|postal code|zip(?: code)?|#{@independent})\h*[:=]\h*/iu

  # Labeled and contact-card anchors provide the same street start.
  def parse(text, start) do
    line = street_line(text, line(text, start))

    if Regex.match?(@street_record, line.value) do
      required = continuation_coverage(text, line, @max_cells)

      case Regex.run(@street, line.value, return: :index) do
        [{0, size}] ->
          {stop, fields, partial} = street(text, line, start + size)

          %{
            span: {start, stop - start},
            coverage: [{start, stop} | fields] ++ required,
            partial?: partial
          }

        nil ->
          # Preserve the record but never treat the broad anchor as a
          # verified street, including when the caller requests a vault.
          field = unowned(start, line.stop)
          %{field | coverage: field.coverage ++ required}
      end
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

  defp street(text, line, base) do
    {street, fields} = split(line)
    stop = verified_stop(text, line.start, street.stop, base)

    cond do
      stop < street.stop ->
        {stop, unparsed_tail(text, stop, line.stop), false}

      fields != [] and credential_tail?(text, street.stop, line.stop) ->
        # A credential is a separate field, not a truncated street.
        {stop, fields, false}

      fields != [] ->
        # Preserve the existing inline prefix (including a known field
        # label) but exclude its value and all following fields.
        {stop, _} = hd(fields)
        {stop, fields, true}

      true ->
        continuation(text, street, following(text, line))
    end
  end

  # Preserve connectors and terminal punctuation in a sentence while
  # keeping its location outside the address reader.
  defp unparsed_tail(text, start, last) do
    value = binary_part(text, start, last - start)

    case Regex.run(@location_intro, value, return: :index) do
      [{0, size}] when start + size < last ->
        stop = if String.ends_with?(value, "."), do: last - 1, else: last
        if start + size < stop, do: [{start + size, stop}], else: [{start, last}]

      _ ->
        [{start, last}]
    end
  end

  defp credential_tail?(text, start, stop) do
    Regex.match?(@credential_tail, binary_part(text, start, stop - start))
  end

  # Only a parsed ZIP or a structured international postcode extends a
  # street reader. A bare 4–6 digit suffix is useful for finding coverage
  # but cannot itself certify that the preceding words are a locality.
  defp verified_stop(text, start, stop, base) do
    {last, _} = parts(text, %{byte_start: start, byte_end: stop})
    rest = binary_part(text, last, stop - last)

    if String.trim(rest) in ["", ","] or
         (stop > base and Regex.match?(@international_city, binary_part(text, base, stop - base))) or
         (last > base and Regex.match?(@international_last, String.trim(rest))),
       do: stop,
       else: min(stop, base)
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

  # Keep unclassified lines pending until a later postal component
  # confirms the layout. They provide coverage only, never permission to
  # read a larger street. Discard the pending suffix at the end of a record.
  defp continuation_coverage(text, prev, left, pending \\ [])
  defp continuation_coverage(_, _, 0, _), do: []

  defp continuation_coverage(text, prev, left, pending) do
    next = following(text, prev)

    cond do
      is_nil(next) ->
        []

      postal_line?(next.value) or (pending == [] and continues?(prev, next)) ->
        buffered = Enum.reverse(pending) |> Enum.flat_map(&cells/1)

        buffered ++
          cells(next) ++
          wrapped_tail(text, next) ++
          continuation_coverage(text, next, left - 1)

      next.overflow or byte_size(next.value) > @max_gap or Regex.match?(@identifier, next.value) ->
        wrapped_tail(text, next)

      true ->
        wrapped_tail(text, next) ++ continuation_coverage(text, next, left - 1, [next | pending])
    end
  end

  defp postal_line?(value) do
    Regex.match?(@unit_hint, value) or Regex.match?(@postal_hint, value) or
      Regex.match?(@state_zip, value) or
      Regex.match?(~r/\A[\p{L}.'’ -]+,\h*[A-Z]{2}\h*\z/u, value)
  end

  defp continues?(prev, next) do
    String.ends_with?(String.trim_trailing(prev.value), ",") or
      Regex.match?(@pending_unit, prev.value) or
      Regex.match?(@adjacent, next.value)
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
    for [_, building, street, city] <-
          Regex.scan(@inline_address, text, return: :index) do
      {owned, fields, partial, location} = inline(text, building, street, city)

      record = %{
        building: building,
        street: owned,
        coverage: fields,
        partial?: partial,
        city: inline_continuation(location, text, city),
        mixed: false
      }

      constrain_inline(text, record)
    end
  end

  # The inline template may also match the same labeled street. A second
  # match must never reopen a tail excluded by the street parser.
  defp constrain_inline(_, %{street: nil} = record), do: record

  defp constrain_inline(text, %{building: {first, _}, street: {start, size}} = record) do
    last = start + size
    value = binary_part(text, first, last - first)

    case Regex.run(@street, value, return: :index) do
      [{0, length}] ->
        stop = verified_stop(text, first, last, first + length)

        if stop < last do
          %{record | street: nil, coverage: [{first, last} | record.coverage], mixed: true}
        else
          record
        end

      nil ->
        # The capture remains a coverage request when its ownership is
        # uncertain, including for international streets without a suffix.
        %{record | mixed: true, coverage: [{start, last} | record.coverage]}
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

    # A locality position establishes a coverage obligation even if a
    # key-like prefix (for instance the state ID) prevents classification.
    unless kind == :inline and Regex.match?(@separate_key, field) and
             not Regex.match?(@state_postcode, field) do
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
      true -> component_capture(value, start, start + size, entity)
    end
  end

  defp component_capture(value, start, last, entity) do
    head = Regex.split(@capture_boundary, value, parts: 2) |> hd() |> String.trim_trailing()

    if verified_component?(entity, head) do
      owned(start, last, start, byte_size(head))
    else
      unowned(start, last)
    end
  end

  defp verified_component?(:person, value) do
    Regex.match?(@person_name, value) and not Regex.match?(@wrapped_pair, value)
  end

  defp verified_component?(:street_address, value) do
    Regex.match?(@number, value) or Regex.match?(@street_name, value) or
      verified_unit?(value)
  end

  defp location_name(value, kind) do
    name = Regex.split(@numeric_token, value, parts: 2) |> hd()

    cond do
      Regex.match?(@identifier, value) or Regex.match?(@unit_field, value) -> nil
      kind == :legacy and Regex.match?(@district, value) -> value
      not Regex.match?(@location_value, name) -> nil
      kind == :inline -> inline_location(value, name)
      true -> name
    end
  end

  defp inline_location(value, name) do
    suffix = binary_part(value, byte_size(name), byte_size(value) - byte_size(name))

    cond do
      Regex.match?(@us_zip, suffix) -> value
      Regex.match?(~r/\A\h+\d{4,}\.?\z/u, suffix) -> nil
      true -> name
    end
  end

  defp inline(text, {first, digits}, {start, size} = street, {city, length}) do
    number_end = first + digits
    # Parse the final cell independently of the street. Every selected
    # recognizer must carry its own coverage through entity filtering.
    tail = line(text, city)
    offset = advance(tail.value, 0, @city)
    location = location_range(tail, offset, :inline)
    stop = city + length
    value = binary_part(text, start, min(size, @max_line)) |> valid_prefix()

    case delimiter(value <> ",") do
      {pos, width} when size <= @max_line ->
        head = binary_part(value, 0, pos) |> String.trim_trailing()
        unit = binary_part(value, pos + width, size - pos - width) |> String.trim()

        location =
          if is_nil(location) or verified_unit?(unit), do: location, else: unowned(city, stop)

        owned = if head != "", do: {start, byte_size(head)}
        last = start + byte_size(head)
        partial = not credential_tail?(text, last, start + size)
        {owned, [{number_end, start}, {last, stop}], partial, location}

      _ when size > @max_line ->
        {nil, [{number_end, stop}], true, location}

      :nomatch ->
        inline_tail(text, number_end, street, tail, offset, location)
    end
  end

  # A bare CR can separate the country from an inline city. The
  # continuation is never part of the value given to a location reader.
  defp inline_continuation(nil, _, _), do: nil

  defp inline_continuation(location, text, {pos, length}) do
    stop = pos + length

    with true <- stop < byte_size(text),
         ?\r <- :binary.at(text, stop),
         %{start: start, stop: last, overflow: false} = next <- following(text, %{stop: stop}),
         true <- Regex.match?(~r/\A\r\h*\z/u, binary_part(text, stop, start - stop)),
         true <- Regex.match?(@location_value, String.trim_trailing(next.value)),
         [_] <- Regex.run(~r/\G\s*+\z/u, text, offset: last, return: :index) do
      %{location | coverage: [{start, last} | location.coverage]}
    else
      _ -> location
    end
  end

  # A standalone postcode anchors the locality from the right. The first
  # comma only establishes where the street ends. Any intervening cells
  # must be protected without being treated as part of the city.
  defp inline_tail(text, number_end, {start, size} = street, tail, offset, location) do
    with true <- Regex.match?(@postcode_last, tail.value),
         [{first, _} | _] = commas <- :binary.matches(text, ",", scope: {start, size}),
         true <- first > start,
         place <- locality_start(text, Enum.reverse(commas), start + size),
         true <- place < start + size,
         %{} = city <- location_range(line(text, place), 0, :inline) do
      extent = advance(text, first, @comma)
      city = %{city | coverage: [{extent, tail.stop} | city.coverage]}
      {{start, first - start}, [{number_end, start}, {first, tail.stop}], true, city}
    else
      _ -> inline_fields(text, number_end, street, tail, offset, location)
    end
  end

  defp locality_start(text, [{pos, _} | earlier], last) do
    start = advance(text, pos, @comma)

    case earlier do
      [{prev, _} | _] when last - start == 2 ->
        if Regex.match?(~r/\A[A-Z]{2}\z/, binary_part(text, start, 2)),
          do: advance(text, prev, @comma),
          else: start

      _ ->
        start
    end
  end

  defp inline_fields(text, number_end, {start, size} = street, tail, offset, location) do
    city = tail.start
    last = start + size
    gap = binary_part(text, last, city - last)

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

  defp verified_unit?(value), do: value != "" and advance(value, 0, @unit) == byte_size(value)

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
