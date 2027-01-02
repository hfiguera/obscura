defmodule Obscura.Anonymizer.Privacy do
  @moduledoc false

  alias Obscura.Anonymizer.Error
  alias Obscura.Internal.CoverageSpan
  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Postal

  # Mixed fields already contribute their entire extent to coverage.
  # They may enforce deletion or a sealed policy, never authorize reads.
  defp sealed?(span, operators) do
    case Map.get(operators, span.entity, operators[:default]) do
      %{type: :replace} -> Map.has_key?(operators, span.entity)
      %{type: type} when type in [:redact, :hash] -> true
      %{type: :mask} = op -> access(op) == 0
      _ -> false
    end
  end

  # Plan before any operator sees the text. Between consecutive endpoints
  # the active set is constant. Always compare the ORIGINAL detections, never
  # a fragment made by an earlier decision.
  def plan(spans, text, operators, strategy, vault) do
    spans =
      spans
      |> Enum.reject(&(Fields.mixed?(&1) and not sealed?(&1, operators)))
      |> Enum.flat_map(&reader_spans(&1, text, operators))
      |> isolate_locations(text, operators)

    if Enum.all?(spans, &static?(Map.get(operators, &1.entity, operators.default), strategy)) or
         (not Map.has_key?(operators, :street_address) and independent?(spans, 0)) do
      {:ok, spans}
    else
      spans
      |> Enum.uniq()
      |> Enum.map(&claim(&1, text, operators, vault))
      |> protect_uncertain_locations(text)
      |> sweep()
    end
  end

  # A model can classify a neighboring answer as a separate place, or
  # return a single prediction across both fields. Apply the same source
  # boundaries to built-in locations from every profile. Coverage is frozen.
  defp isolate_locations(spans, text, operators) do
    case Map.get(operators, :location, operators.default).type do
      type when type in [:replace, :redact] -> spans
      _ -> reject_columns(spans, Postal.restricted_columns(text))
    end
  end

  defp reject_columns(spans, []), do: spans

  defp reject_columns(spans, columns) do
    Enum.reject(spans, fn
      %{entity: :location, recognizer: source} = span when source in [:ner, :location] ->
        Enum.any?(columns, fn {first, last} ->
          span.byte_start < last and span.byte_end > first
        end)

      _ ->
        false
    end)
  end

  # The engine already froze the original coverage. A reader restriction
  # can only remove access. Never trust supplied metadata to widen a span
  # or to introduce a byte offset inside a UTF-8 code point.
  defp reader_spans(%{recognizer: :ner, metadata: %{reader_span: range}} = span, text, ops) do
    case Map.get(ops, span.entity, ops.default).type do
      type when type in [:replace, :redact] -> [span]
      _ -> restrict_reader(span, text, range)
    end
  end

  defp reader_spans(span, _, _), do: [span]

  defp restrict_reader(span, text, {a, b}) when a >= span.byte_start and b <= span.byte_end do
    if CoverageSpan.valid?([CoverageSpan.new(a, b)], text) do
      [%{span | start: a, end: b, byte_start: a, byte_end: b, value: nil}]
    else
      []
    end
  end

  defp restrict_reader(_, _, _), do: []

  # Ordered, disjoint whole detections have one owner at every covered
  # byte. Explicit street rules are excluded above because they can also
  # constrain location readers outside the street's classified extent.
  defp independent?([], _), do: true
  defp independent?([%{metadata: %{partial_field: true}} | _], _), do: false

  defp independent?([span | tail], stop) when span.byte_start >= stop,
    do: independent?(tail, span.byte_end)

  defp independent?(_, _), do: false

  defp static?(%{type: :replace}, _), do: true
  defp static?(%{type: :redact}, :implicit), do: true
  defp static?(_, _), do: false

  defp claim(span, text, operators, vault) do
    config = Map.get(operators, span.entity, operators.default)

    op =
      if match?(%{partial_field: true}, span.metadata),
        do: fragment_operator(config, false, true),
        else: config

    span = if op == config, do: span, else: Map.put(span, :coverage_operator, op)
    {field_end, component, unit_label} = Fields.describe(span, text)

    %{
      span: span,
      op: op,
      explicit: Map.has_key?(operators, span.entity),
      first: span.byte_start,
      last: span.byte_end,
      field_end: field_end,
      component: component,
      unit_label: unit_label,
      access: access(op),
      vault: Map.get(op, :vault) || vault
    }
  end

  defp access(%{type: :mask} = op), do: Map.get(op, :keep_last, 0)
  defp access(%{type: type}) when type in [:custom, :pseudonymize], do: :all
  defp access(_), do: 0

  # A partial postal parse is not evidence that the remaining city belongs
  # to another field. Avoid granting a fallback reader (or weaker mask)
  # access to it. Keep the original offsets for all subsequent decisions.
  defp protect_uncertain_locations(claims, text) do
    addresses = Enum.filter(claims, &(&1.explicit and &1.component == :location))

    Enum.map(claims, fn
      %{explicit: false, span: %{entity: :location}, access: access} = city when access != 0 ->
        if Enum.any?(addresses, &uncertain?(&1, city, text)) do
          replacement = %{type: :replace}
          span = Map.put(city.span, :coverage_operator, replacement)
          %{city | span: span, op: replacement, access: 0, explicit: true}
        else
          city
        end

      other ->
        other
    end)
  end

  defp uncertain?(address, city, text) do
    # After a failed unit parse, the protected city can be outside the
    # shortened street span. Its coverage still constrains fallback reads.
    inline =
      match?(%{recognizer: :location, metadata: %{pattern: :inline_address_city}}, city.span)

    protected =
      inline and Enum.any?(address.span.coverage, &Obscura.Conflict.overlaps?(city.span, &1))

    (protected or encloses?(address, city)) and city.last > address.field_end and
      not Fields.separate_field?(text, address.field_end, city.first)
  end

  defp sweep(claims) do
    claims
    |> Enum.with_index()
    |> Enum.flat_map(fn {claim, id} ->
      [{claim.first, id, Map.put(claim, :id, id)}, {claim.last, id, nil}]
    end)
    |> Enum.sort()
    |> Enum.reduce_while({0, %{}, %{}}, &advance/2)
    |> case do
      :ambiguous ->
        {:error,
         Error.new(:invalid_operator_option,
           field: :conflict_strategy,
           reason: :overlapping_spans
         )}

      {_, _, pieces} ->
        {:ok, pieces |> Map.values() |> Enum.flat_map(&materialize/1)}
    end
  end

  defp advance({stop, id, claim}, {start, active, pieces}) do
    next = if claim, do: Map.put(active, id, claim), else: Map.delete(active, id)
    owners = if start < stop, do: select(Map.values(active)), else: []

    case owners do
      :ambiguous ->
        {:halt, :ambiguous}

      owners ->
        pieces = Enum.reduce(owners, pieces, &append(&2, &1, start, stop))
        {:cont, {stop, next, pieces}}
    end
  end

  # Discard only an inferred component of a configured field. A broader
  # recognizer's coverage past its field boundary yields to a separate field.
  defp select([]), do: []
  defp select([only]), do: [only]

  defp select(active) do
    case Enum.filter(active, &(&1.op.type == :redact)) do
      [] ->
        fields = Enum.reject(active, &component?(&1, active))
        fields |> Enum.reject(&trailing?(&1, fields)) |> permissions()

      deleted ->
        [Enum.min_by(deleted, &{&1.first, -&1.last, &1.span.entity})]
    end
  end

  defp component?(%{explicit: true}, _), do: false

  defp component?(child, active) do
    Enum.any?(active, fn parent ->
      parent.explicit and parent.first <= child.first and child.last <= parent.field_end and
        (parent.component == child.span.entity or unit_label?(parent, child))
    end)
  end

  # A model can label "P.O. Box" as a person. Only the exact parsed
  # designator is a component, never an adjacent name or the unit value.
  defp unit_label?(parent, child),
    do: child.span.entity == :person and parent.unit_label == {child.first, child.last}

  defp trailing?(field, _) when field.field_end == field.last or field.access == 0, do: false
  defp trailing?(field, fields), do: Enum.any?(fields, &(&1.first >= field.field_end))

  # A default placeholder covers a gap. It becomes mandatory for an
  # independent identifier inside a broader field, or across a raw reader.
  defp permissions(fields) do
    {defaults, configured} =
      Enum.split_with(fields, &(not &1.explicit and &1.op.type == :replace))

    {required, fallback} =
      Enum.split_with(defaults, fn d ->
        Enum.any?(configured, &(contains?(&1, d) or (&1.access == :all and not contains?(d, &1))))
      end)

    case required ++ configured do
      [] ->
        defaults

      claims ->
        owners = strongest(claims)

        if owners == :ambiguous or Enum.any?(claims, &(&1.access == :all)),
          do: owners,
          else: owners ++ fallback
    end
  end

  defp contains?(a, b), do: a.first <= b.first and b.last <= a.last
  defp encloses?(a, b), do: contains?(a, b) and not contains?(b, a)

  # Deletion was handled first. Irreversible operators and full masks
  # forbid source access. A partial mask may yield to a narrower vault
  # token, which discloses no characters in the output.
  defp strongest(claims) do
    {sealed, other} = Enum.split_with(claims, &(&1.access == 0))
    if sealed == [], do: select_reader_or_mask(other), else: sealed
  end

  defp select_reader_or_mask(claims) do
    {readers, masks} = Enum.split_with(claims, &(&1.access == :all))
    inner = Enum.reject(readers, &encloses_reader?(&1, readers))
    tokens = Enum.filter(inner, &(&1.op.type == :pseudonymize))

    # Only a token that will actually own this interval may supersede
    # a mask. An intermediate vault cannot authorize a nested callback.
    blocking =
      Enum.reject(masks, fn mask ->
        tokens != [] and Enum.all?(tokens, &encloses?(mask, &1))
      end)

    cond do
      blocking != [] -> strictest_masks(blocking, readers != [])
      tokens != [] -> unique_route(tokens, & &1.vault)
      true -> unique_route(inner, & &1.op)
    end
  end

  defp encloses_reader?(claim, readers) do
    Enum.any?(readers, fn other ->
      (claim.explicit or other.explicit) and claim.span.entity != other.span.entity and
        encloses?(claim, other)
    end)
  end

  # A count alone cannot authorize an interior suffix of a crossing mask.
  defp strictest_masks(masks, blocks_reader?) do
    limit = Enum.min_by(masks, & &1.access).access
    last = Enum.max_by(masks, & &1.last).last

    for mask <- masks, mask.access == limit do
      Map.put(mask, :hide_suffix, blocks_reader? or mask.last < last)
    end
  end

  defp unique_route([first | rest] = claims, destination) do
    if Enum.all?(rest, &(destination.(&1) == destination.(first))), do: claims, else: :ambiguous
  end

  # Rejoin adjacent intervals owned by the same detection before deciding
  # whether a whole-value operator can run.
  defp append(pieces, claim, first, last) do
    hide = Map.get(claim, :hide_suffix, false)

    Map.update(pieces, claim.id, {claim, [{first, last, hide}]}, fn
      {original, [{start, ^first, hidden} | tail]} ->
        {original, [{start, last, hidden or hide} | tail]}

      {original, rest} ->
        {original, [{first, last, hide} | rest]}
    end)
  end

  defp materialize({claim, ranges}), do: Enum.map(ranges, &fragment(claim, &1))

  defp fragment(%{span: span, op: op}, {first, last, hide}) do
    whole = first == span.byte_start and last == span.byte_end

    config = fragment_operator(op, whole, hide or last < span.byte_end)

    cond do
      whole and config == op ->
        span

      whole ->
        Map.put(span, :coverage_operator, config)

      true ->
        %{
          span
          | start: first,
            end: last,
            byte_start: first,
            byte_end: last,
            char_start: nil,
            char_end: nil,
            value: nil
        }
        |> Map.put(:coverage_operator, config)
    end
  end

  defp fragment_operator(%{type: :mask} = op, _, true), do: Map.put(op, :keep_last, 0)

  defp fragment_operator(%{type: type}, false, _) when type in [:hash, :custom],
    do: %{type: :replace}

  defp fragment_operator(op, _, _), do: op
end
