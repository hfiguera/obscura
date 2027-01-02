defmodule Obscura.Recognizer.Postal do
  @moduledoc false

  alias Obscura.Internal.CoverageSpan
  alias Obscura.Recognizer.Address
  alias Obscura.Recognizer.Cues
  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Location
  alias Obscura.Recognizer.Postal.Components
  alias Obscura.Recognizer.Postal.Contact
  alias Obscura.Recognizer.Postal.Layout
  alias Obscura.Recognizer.Postal.Street

  # All cursors and returned ranges are absolute, half-open source bytes.
  # Parse a street, an optional unit and one locality. Overflow remains
  # ambiguous, never a reason to extend the parsed field.
  @max_line 2048
  @max_cells 24
  @max_gap 256
  @independent ~S"birthplace|hometown|destination|where|contact|name|patient|passport|email|phone|dob|ssn|card|country"
  # A comma can introduce either a unit or an independent field. Unknown
  # numeric unit labels before a city retain the conservative unit policy.
  @field_key ~S"(?!(?:apt|suite|ste|unit|fl|bldg|box|city|zip|code)\b)[\p{L}_-]{1,48}+\h*+[:=](?!\h*#?\d+\h*,)"
  @separators "|;｜；"

  # Preserve end-of-input matching for ordinary inline addresses. A
  # delimited record may also end at a line break before unrelated text.
  @inline_address ~r/address:\s*(\d+)\s+(?=[^\r\n]*(?:[#{@separators}]|,\h*(?:\R|[\p{L}_-]+\h*[:=])|\r(?!\n)|\R\s*+\z|\z))([^\r\n]+?)\s*,\s*([^\r\n,]+)(?=[\r\n]|\z)/iu
  # A hard boundary ends every field. With weaker punctuation require
  # evidence of another key or identifier before cutting a street.
  @field_start ~S"(?:passport|account|ref|id|patient|contact|phone)\b|postal\h+code\b|[a-z]{1,3}\d{6,}\b"
  @credential ~S"(?:pin(?=\h*(?:[:=：#]|\d|is\b))|passcode|password|username|otp|lock\h*box|key\h*(?:safe|pad)|(?!(?:zip|postal)\b)[\p{L}-]++\h+code|(?:access|entry|security|delivery|verification|auth|confirmation|one[- ]time)\h+pin)\b"
  @credential_tail ~r/\A[\h,;|\/—–•｜；-]*(?:#{@credential})/iu
  @personal_key ~S"(?:(?:mother['’]s\h+)?(?:full|first|last|middle|maiden|given|family|legal)\h+name|(?:secret|recovery|seed|pass)\h+phrase|(?:booking|confirmation|reference|reservation)\h+(?:number|code|pin)|name)\b"
  @other_field "(?:#{@independent})\\h*[:=：#]|#{@field_key}|#{@field_start}|(?:-\\h+)?(?:#{@credential}|#{@personal_key})"
  @delimiter ~r/[#{@separators}]|(?:,|(?<=\S)\h|[\/—–•])(?=\h*+(?:#{@other_field}))/iu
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
  @street_suffix Street.suffix()
  # A record anchor is evidence for coverage even if a separator or an
  # unfamiliar layout prevents assigning its contents to a reader.
  @street_record ~r/\A\d+(?:\s++|(?=[#{@separators}]))(?![\p{L}_-]+\h*[:=])[^\r\n,]+?\b#{@street_suffix}\b/iu
  @location_intro ~r/\A\h+(?:(?:i|he|she)\h+(?:grew up in|was born in)|shipping to|and my destination is|hometown\h*-|my previous address was in)\h+/iu
  @person_name ~r/\A#{@place_word}(?:\s+#{@place_word}){0,3}\z/u
  # Two complete lines may be a compound surname or another field.
  # Without a known boundary neither interpretation authorizes a reader.
  @wrapped_pair ~r/\h+\S+\h*\R\s*\S+\h+\S/u
  @unit_key Street.unit_key()
  # Coverage uses the postal layout independently of the strict unit
  # grammar used to grant a reader access to a unit value.
  @unit_label ~S"(?:apt|apartment|suite|ste|unit|flat|room|floor|fl|bldg)"
  @unit_field ~r/\A#{@unit_label}\b/iu
  @unit_hint ~r/\A(?:#{@unit_key}|#|#{@unit_label}\b|(?:apt|suite|ste|unit)[\p{L}\d-]{1,16}\b)/iu
  @pending_unit ~r/\A(?:#{@unit_label}\.?\h*(?:no\.?)?\h*[:=]?\h*#?|#)\h*\z/iu
  @adjacent ~r/\A(?:#{@other_field}|(?:#{@independent}|reference|postal code|zip)\b(?=\h|[:=：#]))/iu
  @international Street.international()
  @postcode "(?:#{@international}|\\d{4,6}(?:-\\d{4})?)"
  @postal_hint ~r/\A(?:#{@postcode}\h+\p{L}|[\p{L}.'’ -]+(?:,\h*[a-z]{2})?,?\h+#{@postcode}\b)/iu
  @postcode_first ~r/\G#{@postcode}\h+(?=\p{L})/iu
  @postcode_last ~r/\A#{@postcode}\.?\h*\z/iu
  @city ~r/\G(?:city|location)\h*[:=]\h*/iu
  @comma ~r/\G,\h*/u
  @state_zip ~r/,\h*[a-z]{2}\h+\d{5}(?:-\d{4})?\b/iu
  @wrapped_locality ~r/\G[^,\r\n]{1,180},\s{0,#{@max_gap}}[a-z]{2}\s{1,#{@max_gap}}\d{5}(?:-\d{4})?\b/iu
  @label ~r/\A\h*(?:city|state|province|postal code|zip(?: code)?|#{@independent})\h*[:=]\h*/iu

  # Anchors can overlap or be repeated by a contact-card template. This
  # index lives only for one recognizer call and never reaches a result.
  def parse_many(_, []), do: %{}

  def parse_many(text, starts) do
    {fields, _} =
      Enum.reduce(starts, {%{}, %{}}, fn start, {fields, lines} = acc ->
        if Map.has_key?(fields, start) do
          acc
        else
          {field, lines} = parse(text, start, lines)
          {Map.put(fields, start, field), lines}
        end
      end)

    fields
  end

  defp parse(text, start, lines) do
    line = street_line(text, line(text, start))

    if Regex.match?(@street_record, line.value) do
      {required, lines} = continuation_coverage(text, line, @max_cells, [], lines)
      {field, lines} = street(text, line, lines)
      {Map.put(field, :continuation, required), lines}
    else
      {nil, lines}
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

  # Collect at most one unit line and one locality line. Only the
  # grammar can grant a reader the entire candidate, including separators.
  defp street(text, line, lines) do
    {boundary, lines} = cached_boundary(line, lines)
    {head, fields} = split(line, boundary)
    {last, extra} = if fields == [], do: candidate_end(text, head, lines), else: {head.stop, []}
    value = binary_part(text, line.start, last - line.start)
    # Street.parse returns relative coordinates only. Always rebase
    # against this anchor and keep its independent continuation list.
    {parsed, lines} = cached(lines, {:street, value}, fn -> Street.parse(value) end)
    {street_result(parsed, text, line, last, fields, extra), lines}
  end

  defp street_result(parsed, text, line, last, fields, extra) do
    case parsed do
      nil ->
        unowned(line.start, line.stop)

      %{complete?: false, base: base} ->
        stop = line.start + base
        street_field(line.start, stop, unparsed_tail(text, stop, line.stop), false)

      _ ->
        partial = fields != [] and not credential_tail?(text, last, line.stop)
        # A partial label remains protected up to its value.
        stop = if partial, do: elem(hd(fields), 0), else: last
        street_field(line.start, stop, fields ++ extra, partial)
    end
  end

  defp street_field(start, stop, fields, partial) do
    %{span: {start, stop - start}, coverage: [{start, stop} | fields], partial?: partial}
  end

  defp candidate_end(text, head, lines) do
    next = next_line(text, head, lines)

    if next && not next.overflow && Street.unit_size(next.value) > 0 do
      {unit, fields} = split(next)

      if fields == [],
        do: locality_end(unit, next_line(text, next, lines)),
        else: {unit.stop, fields}
    else
      locality_end(head, next)
    end
  end

  defp next_line(text, %{stop: stop} = line, lines) do
    case lines do
      %{^stop => nil} -> nil
      %{^stop => entry} -> entry.line
      _ -> following(text, line)
    end
  end

  defp locality_end(prev, %{overflow: false} = line) do
    if String.ends_with?(String.trim_trailing(prev.value), ",") or
         Regex.match?(@state_zip, line.value) do
      {city, fields} = split(line)
      {city.stop, fields}
    else
      {prev.stop, []}
    end
  end

  defp locality_end(prev, _), do: {prev.stop, []}

  # Preserve connectors and terminal punctuation in a sentence while
  # keeping its location outside the address reader.
  defp unparsed_tail(_, stop, stop), do: []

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

  # Cache facts about the next physical line by the offset before its
  # leading whitespace. Pending lines, remaining depth and the previous
  # field's grammar belong to the individual scan, never to the cache.
  defp continuation_coverage(_, _, 0, _, lines), do: {[], lines}

  defp continuation_coverage(text, prev, left, pending, lines) do
    {entry, lines} = continuation(text, prev.stop, lines)

    case entry do
      nil ->
        {[], lines}

      next ->
        cond do
          next.postal or (pending == [] and (next.adjacent or open_line?(prev.value))) ->
            {tail, lines} = continuation_coverage(text, next.line, left - 1, [], lines)
            ranges = next.cells ++ next.wrapped ++ tail
            {Enum.reduce(pending, ranges, &Kernel.++/2), lines}

          next.terminal ->
            {next.wrapped, lines}

          true ->
            {tail, lines} =
              continuation_coverage(text, next.line, left - 1, [next.cells | pending], lines)

            {next.wrapped ++ tail, lines}
        end
    end
  end

  defp continuation(text, stop, lines) do
    case lines do
      %{^stop => entry} ->
        {entry, lines}

      _ ->
        next = following(text, %{stop: stop})
        {entry, lines} = if next, do: classify_line(text, next, lines), else: {nil, lines}
        {entry, Map.put(lines, stop, entry)}
    end
  end

  # The delimiter is relative to the bounded value. Reuse it for repeated
  # lines without sharing any absolute offset or operator permission.
  defp cached_boundary(%{value: value}, lines) do
    cached(lines, {:boundary, value}, fn -> delimiter(value) end)
  end

  defp cached(lines, key, compute) do
    case lines do
      %{^key => result} ->
        {result, lines}

      _ ->
        result = compute.()
        {result, Map.put(lines, key, result)}
    end
  end

  # Only shortcut an independent single-token value after ruling out
  # delimiters. Even a token such as "passport" can start another field.
  @single_field ~r/\A(?:#{@independent})\h*[:=]\h*([\p{L}\d@._+-]+)\z/iu

  defp classify_line(text, line, lines) do
    {boundary, lines} = cached_boundary(line, lines)
    line = Map.put(line, :boundary, boundary)
    {classify_line(text, line), lines}
  end

  defp classify_line(text, line) do
    case not line.overflow and line.boundary == :nomatch and
           Regex.run(@single_field, line.value, return: :index) do
      [_, {offset, size}] ->
        first = line.start + offset
        range = CoverageSpan.new(first, first + size)

        %{
          line: line,
          postal: false,
          adjacent: true,
          terminal: true,
          cells: [range],
          wrapped: []
        }

      _ ->
        classify_composite(text, line)
    end
  end

  defp classify_composite(text, line) do
    value = line.value
    postal = postal_line?(value)
    adjacent = not postal and Regex.match?(@adjacent, value)

    terminal =
      line.overflow or byte_size(value) > @max_gap or
        (adjacent and Regex.match?(@identifier, value))

    %{
      line: line,
      postal: postal,
      adjacent: adjacent,
      terminal: terminal,
      cells: ranges(cells(line, line.boundary)),
      wrapped: ranges(wrapped_tail(text, line))
    }
  end

  defp ranges(cells), do: Enum.map(cells, fn {a, b} -> CoverageSpan.new(a, b) end)

  defp postal_line?(value) do
    Regex.match?(@state_zip, value) or Regex.match?(@unit_hint, value) or
      Regex.match?(@postal_hint, value) or
      Regex.match?(~r/\A[\p{L}.'’ -]+,\h*[A-Z]{2}\h*\z/u, value)
  end

  defp open_line?(value) do
    String.ends_with?(String.trim_trailing(value), ",") or Regex.match?(@pending_unit, value)
  end

  # A wrapped state or ZIP extends protection without extending the
  # classified locality across lines.
  defp wrapped_tail(text, line) do
    case Regex.run(@wrapped_locality, text, offset: line.start, return: :index) do
      [{start, size}] when start + size > line.stop -> [{start, start + size}]
      _ -> []
    end
  end

  # Both recognizers consume the same record. A match for coverage
  # does not authorize a reader for a guessed city or a subsequent field.
  def records(text, opts) do
    cues = cues(text)

    inline =
      if is_map_key(cues, "address:") and is_map_key(cues, :comma),
        do: parse_inline_records(text),
        else: []

    locality? =
      inline != [] or is_map_key(cues, "birthplace") or is_map_key(cues, "country") or
        is_map_key(cues, "destination")

    cues = mark(cues, :locality, locality?)

    {streets, places} =
      if Deterministic.extended_identifiers?(opts),
        do: Layout.scan(text, inline, cues),
        else: {[], []}

    %{inline: inline, streets: streets, places: places, cues: cues}
  end

  @shared_rules [{"box", :box}, {"zip", :zip}, {"apt.", :unit}, {"suite", :unit}]

  @literals Cues.literals([
              @shared_rules,
              Address.postal_rules(),
              Location.postal_rules(),
              Layout.field_rules()
            ])

  # Only use the folded copy to select candidate rules. The recognizers
  # recheck case and offsets in the original text, including for long s.
  def cues(text) do
    lower = String.downcase(text, :ascii)
    folded = if String.contains?(lower, "ſ"), do: String.replace(lower, "ſ", "s"), else: lower

    found = Cues.select(__MODULE__, folded, @literals)
    multiline? = String.contains?(text, "\n")
    numbered? = Components.numbered?(text)

    found
    |> mark(:comma, String.contains?(text, ","))
    |> mark(:multiline, multiline?)
    |> mark(:block, multiline? and (is_map_key(found, "apt.") or is_map_key(found, "suite")))
    |> mark(:numbered, numbered?)
    |> mark(:break, numbered? and (multiline? or Components.line_break?(text)))
  end

  defp mark(found, key, true), do: Map.put(found, key, true)
  defp mark(found, _, false), do: found

  defp parse_inline_records(text) do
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

    case Street.parse(value) do
      %{complete?: true} -> record
      nil -> %{record | mixed: true, coverage: [{start, last} | record.coverage]}
      _ -> %{record | street: nil, coverage: [{first, last} | record.coverage], mixed: true}
    end
  end

  def locations(text) do
    for [{pos, size}] <- Regex.scan(@location_field, text, return: :index),
        location = location_range(line(text, pos + size), 0, :field),
        do: location
  end

  @address ~r/^[ \t*#-]*(?:[A-Za-z ]{0,20} )?Address[ \t*]*:[ \t*]*([^\n\r]+)/im

  def address_fields(text) do
    for [_, range] <- Regex.scan(@address, text, return: :index), do: range
  end

  # Treat a slash or detached dash as a separator, but preserve hyphens
  # within words. A separator alone can still introduce a unit or place.
  @column ~r/[\t,;|｜；—–•\/]|\h{2,}|\h-(?=\h)/u
  @place_key ~r/\A\h*(?:#{Layout.location_key_pattern()}|where)\h*[:=：]/iu
  @unit_cell ~r/\A\h*#{Components.unit_pattern()}\h*\z/u
  @assignment ~r/[\p{L}\p{M}\p{N}_]\h*(?:[:=：]|\#(?=\h*[\p{L}\p{N}]))/u
  @bare_id ~r/\A\h*[\p{L}\p{M}_-]++\h+id\b/iu
  @reader_field ~r"""
  (?:\A|(?<!\h)\h)(?=\h*+(?:#{@credential}|#{@personal_key}|(?:passport|phone|email|ssn)\b|[^\s,;|｜；]+@))
  """iux

  # Compute this from the source, independently of model predictions.
  # With only whitespace before an unknown label, we cannot tell how
  # many words belong to the place. Withhold the ambiguous component.
  def reader_limit(value) do
    stops = Regex.scan(@column, value, return: :index, capture: :first)
    column_limit(value, 0, 0, stops ++ [[{byte_size(value), 0}]])
  end

  defp column_limit(value, boundary, start, [[{stop, size}] | rest]) do
    cell = binary_part(value, start, stop - start)
    limit = first_boundary(@reader_field, cell)
    prefix = binary_part(cell, 0, limit)

    cond do
      labeled?(prefix) or (start > 0 and Regex.match?(@bare_id, cell)) -> boundary
      limit == 0 and cell != "" -> boundary
      limit < byte_size(cell) -> start + limit
      rest == [] -> stop
      true -> column_limit(value, stop, stop + size, rest)
    end
  end

  defp labeled?(cell) do
    start = Street.advance(cell, 0, @place_key)

    Regex.match?(@assignment, binary_part(cell, start, byte_size(cell) - start)) and
      not Regex.match?(@unit_cell, cell)
  end

  defp first_boundary(pattern, value) do
    case Regex.run(pattern, value, return: :index) do
      [{pos, _}] -> pos
      nil -> byte_size(value)
    end
  end

  def restricted_columns(text) do
    for {first, length} <- address_fields(text),
        limit = reader_limit(binary_part(text, first, length)),
        limit < length,
        do: {first + limit, first + length}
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
    offset = Street.advance(field, 0, @postcode_first)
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

  def contact_fields(text, {start, size} = span) do
    field = capture(text, span, :street_address)

    with %{mixed: true} <- field,
         true <- size <= @max_line,
         value = binary_part(text, start, size),
         true <- String.contains?(value, "**"),
         ranges = Contact.protected_ranges(value),
         true <- length(ranges) <= @max_cells do
      for {first, last} <- ranges, do: unowned(start + first, start + last)
    else
      _ -> [field]
    end
  end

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
    Regex.match?(@number, value) or Street.name?(value) or verified_unit?(value)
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
    offset = Street.advance(tail.value, 0, @city)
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
      extent = Street.advance(text, first, @comma)
      city = %{city | coverage: [{extent, tail.stop} | city.coverage]}
      {{start, first - start}, [{number_end, start}, {first, tail.stop}], true, city}
    else
      _ -> inline_fields(text, number_end, street, tail, offset, location)
    end
  end

  defp locality_start(text, [{pos, _} | earlier], last) do
    start = Street.advance(text, pos, @comma)

    case earlier do
      [{prev, _} | _] when last - start == 2 ->
        if Regex.match?(~r/\A[A-Z]{2}\z/, binary_part(text, start, 2)),
          do: Street.advance(text, prev, @comma),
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

  defp split(%{boundary: boundary} = line), do: split(line, boundary)
  defp split(line), do: split(line, delimiter(line.value))

  defp split(%{overflow: true} = line, _),
    do: {%{line | stop: line.start, value: ""}, cells(line)}

  defp split(line, boundary) do
    case boundary do
      :nomatch ->
        {line, []}

      {pos, width} ->
        head = binary_part(line.value, 0, pos) |> String.trim_trailing()
        stop = line.start + byte_size(head)
        fields = scan(line, pos + width, stop, @max_cells, [])
        {%{line | value: head, stop: stop}, fields}
    end
  end

  defp cells(%{overflow: true} = line, _), do: cells(line)
  defp cells(line, :nomatch), do: cell(line.value, line.start, line.start, [])

  defp cells(line, {pos, width}) do
    before = binary_part(line.value, 0, pos)
    acc = cell(before, line.start, line.start, [])
    scan(line, pos + width, line.start + pos, @max_cells - 1, acc)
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

    case Street.parse(value) do
      nil -> {offset, nil}
      %{stop: stop, label: nil} -> {offset + stop, nil}
      %{stop: stop, label: {at, len}} -> {offset + stop, {offset + at, offset + at + len}}
    end
  end

  defp verified_unit?(value), do: value != "" and Street.unit_size(value) == byte_size(value)
end
