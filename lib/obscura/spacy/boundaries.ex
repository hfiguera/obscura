defmodule Obscura.Spacy.Boundaries do
  @moduledoc false

  alias Obscura.Internal.CoverageSpan
  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Postal
  alias Obscura.Recognizer.Postal.Layout

  @next_field ~r/\n[ \t]*(?:[-*#]+[ \t]*)?[A-Za-z][A-Za-z ()\/]{1,40}:/
  @address ~r/^[ \t*#-]*(?:[A-Za-z ]{0,20} )?Address[ \t*]*:[ \t*]*([^\n\r]+)/im
  @inline_field ~r/[,;][ \t*]*[A-Za-z][A-Za-z ]{1,30}:/
  @title ~r/\b(?:Mr|Mrs|Ms|Mx|Dr|Prof)\.?[ \t]+$/
  @column ~r/[|｜;；]/u
  @trim ~c" \t\r\n*_`\"[]():;,"

  # A form field can justify extra irreversible protection. It cannot
  # authorize a reader to see more than the underlying prediction.
  def normalize(text, results) do
    addresses = address_fields(text)

    results
    |> Enum.map(&normalize_span(text, &1, addresses))
    |> Enum.uniq_by(&{&1.source_entity, &1.byte_start, &1.byte_end, &1.metadata[:reader_span]})
  end

  defp normalize_span(text, result, addresses) do
    first = result.byte_start
    last = result.byte_end
    window = binary_part(text, first, min(last - first + 64, byte_size(text) - first))

    stop =
      case Regex.run(@next_field, window, return: :index) do
        [{offset, _}] when offset < last - first -> first + offset
        _ -> last
      end

    {start, stop} = trim(text, first, stop)
    span = slice(result, text, start, stop)
    # Token alignment can absorb formatting outside the worker offsets.
    # Keep any previously protected bytes without assigning them to a reader.
    span = if result.metadata[:model_boundary_adjusted], do: cover(span, first, last), else: span
    address = Enum.find(addresses, &(start >= &1.first and start < &1.last))

    span
    |> protect_form(text, address)
    |> limit_alignment()
    |> Layout.protect(text)
  end

  # Alignment may extend a token at either end. Intersect that adjustment
  # with any restriction already imposed by the form.
  defp limit_alignment(%{metadata: %{model_boundary_adjusted: true} = meta} = span) do
    case Map.get(meta, :reader_span, {span.byte_start, span.byte_end}) do
      :none ->
        span

      {a, b} ->
        restrict(
          span,
          {max(a, meta.model_original_byte_start), min(b, meta.model_original_byte_end)}
        )
    end
  end

  defp limit_alignment(span), do: span

  # The worker can return a credential as a separate FAC, GPE or PERSON.
  defp protect_form(span, _, %{limit: limit} = address) when span.byte_start >= limit,
    do: span |> restrict(:none) |> protect_address(address)

  # A name prediction can straddle a labeled country and the next name.
  # Leave the independently detected country available to its own operator.
  defp protect_form(%{entity: :person} = span, text, address) do
    cond do
      address != nil and Fields.separate_field?(text, address.first, span.byte_start) ->
        restrict(span, :none)

      composite?(span, address) ->
        split_field(span, text, address.limit)

      true ->
        include_title(span, text)
    end
  end

  defp protect_form(span, text, address) do
    cond do
      Layout.numbered_street?(span, text, address) ->
        span |> restrict(:none) |> protect_address(address)

      composite?(span, address) ->
        span |> split_field(text, address.limit) |> protect_address(address)

      is_nil(address) or span.byte_end > address.stop ->
        span

      true ->
        expand(span, text, address.first, address.stop)
    end
  end

  defp composite?(_, nil), do: false
  defp composite?(span, address), do: address.composite or span.byte_end > address.limit

  # Separate predictions on opposite sides of a column can both be
  # legitimate. Never turn a crossing into a single reader input.
  defp split_field(span, text, limit) do
    value = binary_part(text, span.byte_start, span.byte_end - span.byte_start)

    case Regex.run(@column, value, return: :index) do
      [{pos, _}] -> narrow(span, text, min(limit, span.byte_start + pos))
      nil when span.byte_end > limit -> narrow(span, text, limit)
      nil -> span
    end
  end

  # An ordinary address or titled name still has its original analysis
  # extent. Only the unexpanded prediction can be used by a value reader.
  defp expand(span, text, first, last)
       when first <= span.byte_start and last >= span.byte_end and
              (first < span.byte_start or last > span.byte_end) do
    span |> restrict({span.byte_start, span.byte_end}) |> slice(text, first, last)
  end

  defp expand(span, _, _, _), do: span

  defp restrict(span, range), do: put_in(span.metadata[:reader_span], range)

  defp narrow(span, text, limit) do
    {first, last} = trim(text, span.byte_start, limit)

    if first < last do
      span |> slice(text, first, last) |> cover(span.byte_start, span.byte_end)
    else
      restrict(span, :none)
    end
  end

  defp include_title(span, text) do
    offset = max(span.byte_start - 80, 0)
    prefix = binary_part(text, offset, span.byte_start - offset)

    case Regex.run(@title, prefix, return: :index) do
      [{pos, _}] -> expand(span, text, offset + pos, span.byte_end)
      nil -> span
    end
  end

  defp protect_address(%{entity: :location} = span, %{first: a, stop: b})
       when span.byte_end <= b do
    # An allow-listed city must not also release the adjoining credential.
    span = put_in(span.metadata[:protected_form], {a, b})
    cover(span, a, b)
  end

  defp protect_address(span, _), do: span

  defp slice(span, text, first, last) when first < last do
    value = if span.text, do: binary_part(text, first, last - first)
    %{span | byte_start: first, start: first, byte_end: last, end: last, text: value}
  end

  defp slice(span, _, _, _), do: span

  defp cover(span, first, last) do
    ranges =
      for {a, b} <- [{first, span.byte_start}, {span.byte_end, last}],
          a < b,
          do: CoverageSpan.new(a, b)

    %{span | coverage: CoverageSpan.union(ranges ++ span.coverage)}
  end

  defp address_fields(text) do
    for [_, {first, length}] <- Regex.scan(@address, text, return: :index),
        length <= 256 do
      value = binary_part(text, first, length)

      stop =
        case Regex.run(@inline_field, value, return: :index) do
          [{offset, _}] -> first + offset
          _ -> first + length
        end

      {start, stop} = trim(text, first, stop)
      limit = Postal.reader_limit(value)

      %{
        first: start,
        last: first + length,
        stop: stop,
        limit: first + limit,
        composite: Regex.match?(@column, value) or first + limit < stop
      }
    end
  end

  defp trim(text, first, last) when first < last do
    cond do
      :binary.at(text, first) in @trim -> trim(text, first + 1, last)
      :binary.at(text, last - 1) in @trim -> trim(text, first, last - 1)
      true -> {first, last}
    end
  end

  defp trim(_text, first, last), do: {first, last}
end
