defmodule Obscura.Anonymizer.Coverage do
  @moduledoc false

  alias Obscura.Anonymizer.Error
  alias Obscura.Conflict
  alias Obscura.Recognizer.Address

  # Keep accepted candidates until we know which operators actually overlap.
  # Otherwise a structured identifier can discard the rest of a model span.
  def analyzer_options(analyze_opts, anonymize_opts) do
    operators = Keyword.get(anonymize_opts, :operators, %{})

    cond do
      not is_map(operators) ->
        analyze_opts

      deletes?(operators) or explicit_routes?(operators) or protection_limits(operators) != %{} ->
        Keyword.put(analyze_opts, :conflict_strategy, :none)

      Map.get(operators, :conflict_policy) in [nil, :none, false] ->
        Keyword.put_new(analyze_opts, :conflict_strategy, :none)

      true ->
        analyze_opts
    end
  end

  defp deletes?(operators),
    do: Enum.any?(operators, fn {_, op} -> match?(%{type: :redact}, op) end)

  defp explicit_routes?(operators),
    do:
      Enum.any?(operators, fn {key, op} ->
        key != :default and source_access(op) == :all
      end)

  def operator_for(%{coverage_operator: operator}, _operators), do: operator
  def operator_for(span, operators), do: Map.get(operators, span.entity, operators.default)

  def protect_spans(spans, text, operators, strategy) do
    spans = isolate_deletions(spans, operators, strategy)

    limits = protection_limits(operators)

    if explicit_routes?(operators) or map_size(limits) > 0 do
      spans
      |> discard_components(operators, [:email, :url], :domain)
      |> discard_components(
        operators,
        [:street_address],
        :location,
        &Address.postal_end(text, &1)
      )
      |> isolate_address_fields(text, operators)
      |> isolate_nested_routes(operators)
      |> isolate_remaining_tokens(operators)
      |> isolate_protections(operators, limits)
    else
      spans
    end
  end

  # A dotted username or URL host can match the domain recognizer. A city
  # can be part of a street address. Keep explicit child policies intact.
  defp discard_components(spans, operators, parents, child, component_end \\ & &1.byte_end) do
    parents =
      Enum.filter(parents, fn entity ->
        op = Map.get(operators, entity)

        if child == :location and operators.default.type != :replace,
          do: match?(%{type: :pseudonymize}, op),
          else: source_access(op) != 0
      end)

    if parents == [] or Map.has_key?(operators, child) do
      spans
    else
      nested = nested_spans(spans, &(&1.entity in parents), &(&1.entity == child), component_end)
      Enum.reject(spans, &MapSet.member?(nested, &1))
    end
  end

  # A labeled address can extend into the next field. Reserve a replacement
  # even if it wraps past the end of the line. An explicit callback on a
  # separate field also takes precedence over a partial address mask.
  defp isolate_address_fields(spans, text, operators) do
    {addresses, other} =
      Enum.split_with(spans, fn span ->
        span.entity == :street_address and source_access(operator_for(span, operators)) != 0
      end)

    if addresses == [] do
      spans
    else
      fields = Enum.filter(other, &(operator_for(&1, operators).type in [:replace, :custom]))

      isolated =
        exclude_ranges(addresses, fields, operators, fn address, overlaps ->
          stop = Address.postal_end(text, address)
          cuts = Enum.filter(overlaps, &separate_field?(&1, address, stop, operators))
          {address, cuts}
        end)

      isolated ++ other
    end
  end

  defp separate_field?(field, address, stop, operators) do
    case operator_for(field, operators).type do
      :replace ->
        crosses?(address, field)

      :custom ->
        Map.has_key?(operators, field.entity) and stop > address.byte_start and
          field.byte_start >= stop
    end
  end

  # Track the furthest end of any enclosing candidate in source order.
  defp nested_spans(spans, outer?, inner?, component_end \\ & &1.byte_end) do
    {nested, _} =
      spans
      |> Enum.sort_by(&{&1.byte_start, -&1.byte_end, not outer?.(&1)})
      |> Enum.reduce({MapSet.new(), 0}, fn span, {found, stop} ->
        cond do
          outer?.(span) -> {found, max(stop, component_end.(span))}
          span.byte_end <= stop and inner?.(span) -> {MapSet.put(found, span), stop}
          true -> {found, stop}
        end
      end)

    nested
  end

  # Both vaults and callbacks consume source bytes. Reserve nested fields
  # using their effective operator, including a route inherited from default.
  defp isolate_nested_routes(spans, operators) do
    routes = Enum.filter(spans, &(source_access(operator_for(&1, operators)) == :all))

    exclude_ranges(spans, routes, operators, fn span, overlaps ->
      config = operator_for(span, operators)
      cuts = Enum.filter(overlaps, &reserve_nested?(span, &1, config, operators))

      # If a mask blocks a callback or crosses a token, the shared bytes
      # cannot become a visible suffix.
      if config.type == :mask and
           Enum.any?(
             overlaps,
             &(crosses?(span, &1) or operator_for(&1, operators).type == :custom)
           ) do
        {Map.put(span, :coverage_operator, Map.put(config, :keep_last, 0)), cuts}
      else
        {span, cuts}
      end
    end)
  end

  defp reserve_nested?(outer, inner, config, operators) do
    explicit? = Map.has_key?(operators, outer.entity)

    outer.entity != inner.entity and contains?(outer, inner) and
      (explicit? or Map.has_key?(operators, inner.entity)) and
      yields_to_route?(config, operator_for(inner, operators), explicit?, contains?(inner, outer))
  end

  # Vaults and callbacks yield only to strictly narrower fields.
  defp yields_to_route?(%{type: type}, _, _, same_range?) when type in [:custom, :pseudonymize],
    do: not same_range?

  # A callback cannot bypass a mask or hash. A token can safely replace
  # a suffix that a partial mask would reveal.
  defp yields_to_route?(config, %{type: :custom}, explicit?, _),
    do: not explicit? and config.type == :replace

  defp yields_to_route?(config, _, explicit?, _), do: not explicit? or source_access(config) != 0

  defp contains?(a, b), do: a.byte_start <= b.byte_start and a.byte_end >= b.byte_end
  defp crosses?(a, b), do: not contains?(a, b) and not contains?(b, a)

  # Resolve ties and crossings only after reserving nested fields. Otherwise
  # two overlapping operators could each surrender the same source bytes.
  defp isolate_remaining_tokens(spans, operators) do
    {tokens, other} = Enum.split_with(spans, &(operator_for(&1, operators).type == :pseudonymize))
    {assigned, inherited} = Enum.split_with(tokens, &Map.has_key?(operators, &1.entity))
    {callbacks, rest} = Enum.split_with(other, &(operator_for(&1, operators).type == :custom))

    rest ++
      assigned ++
      exclude_ranges(inherited, assigned, operators) ++
      exclude_ranges(callbacks, tokens, operators)
  end

  # Any remaining overlap between different vaults has no unique owner.
  # Validate before conflict selection and before the first vault write.
  def validate_vaults(spans, operators, default_vault) do
    if explicit_routes?(operators) do
      routes =
        for span <- spans,
            %{type: :pseudonymize} = op <- [operator_for(span, operators)],
            do: {span.byte_start, span.byte_end, Map.get(op, :vault) || default_vault}

      routes |> Enum.sort() |> check_routes(0, nil)
    else
      :ok
    end
  end

  defp check_routes([], _, _), do: :ok

  defp check_routes([{first, _, vault} | _], stop, previous)
       when first < stop and vault != previous, do: overlap_error()

  defp check_routes([{_, last, vault} | rest], stop, _),
    do: check_routes(rest, max(stop, last), vault)

  # A vault or custom callback receives the entire source. A partial mask
  # may reveal only the suffix allowed by the stricter operator.
  defp protection_limits(operators) do
    # The analyzer sees raw options before the engine adds its fallback.
    operators = Map.put_new(operators, :default, %{type: :replace})

    maximum =
      Enum.reduce_while(operators, 0, fn {_, op}, acc ->
        case source_access(op) do
          :all -> {:halt, :all}
          n -> {:cont, max(n, acc)}
        end
      end)

    for {key, %{type: type} = op} <- operators,
        type in [:mask, :hash, :replace],
        limit = source_access(op),
        maximum == :all or maximum > limit,
        into: %{},
        do: {key, limit}
  end

  defp source_access(%{type: :mask, keep_last: n}), do: n
  defp source_access(%{type: type}) when type in [:pseudonymize, :custom], do: :all
  defp source_access(_), do: 0

  defp isolate_protections(spans, _operators, limits) when map_size(limits) == 0, do: spans

  defp isolate_protections(spans, operators, limits) do
    protected = protected_ranges(spans, operators, limits)

    spans
    |> Enum.group_by(&source_access(operator_for(&1, operators)))
    |> Enum.flat_map(fn {exposed, group} ->
      cuts = for {span, limit} <- protected, exposed == :all or exposed > limit, do: span
      exclude_ranges(group, cuts, operators)
    end)
  end

  # A default placeholder protects a nested identifier. A crossing
  # placeholder still fills the uncovered gap after the explicit operator.
  defp protected_ranges(spans, %{default: %{type: :replace}} = operators, limits) do
    nested =
      nested_spans(
        spans,
        &(source_access(operator_for(&1, operators)) != 0),
        &(not Map.has_key?(operators, &1.entity))
      )

    explicit = for span <- spans, limit = Map.get(limits, span.entity), do: {span, limit}
    Enum.map(nested, &{&1, 0}) ++ explicit
  end

  defp protected_ranges(spans, operators, limits) do
    for span <- spans,
        key = if(Map.has_key?(operators, span.entity), do: span.entity, else: :default),
        limit = Map.get(limits, key),
        do: {span, limit}
  end

  # Reserve deleted bytes before a conflict policy can discard the detection
  # or another operator can store, expose or forward the original value.
  defp isolate_deletions(spans, operators, strategy) do
    if deletes?(operators) do
      {deleted, other} = Enum.split_with(spans, &(operator_for(&1, operators).type == :redact))

      case deleted do
        [] ->
          spans

        _ ->
          {:ok, ranges} = resolve(deleted, operators, :implicit)
          # Static replacements already merge safely with deletions by default.
          {static, rest} =
            Enum.split_with(
              other,
              &(strategy == :implicit and operator_for(&1, operators).type == :replace)
            )

          ranges ++ static ++ exclude_ranges(rest, ranges, operators)
      end
    else
      spans
    end
  end

  defp exclude_ranges(spans, ranges, operators, select_cuts \\ nil)
  defp exclude_ranges(spans, [], _operators, _select_cuts), do: spans

  defp exclude_ranges(spans, ranges, operators, select_cuts) do
    spans
    |> Enum.sort_by(& &1.byte_start)
    |> Enum.flat_map_reduce(Enum.sort_by(ranges, & &1.byte_start), fn span, remaining ->
      remaining = Enum.drop_while(remaining, &(&1.byte_end <= span.byte_start))

      {span, cuts} =
        if select_cuts do
          overlaps =
            remaining
            |> Enum.take_while(&(&1.byte_start < span.byte_end))
            |> Enum.filter(&(&1.byte_end > span.byte_start))

          select_cuts.(span, overlaps)
        else
          {span, remaining}
        end

      {subtract(span, span.byte_start, cuts, operator_for(span, operators)), remaining}
    end)
    |> elem(0)
  end

  defp subtract(span, start, [cut | rest], config) when cut.byte_start < span.byte_end do
    fragment(span, start, cut.byte_start, config) ++
      subtract(span, max(start, cut.byte_end), rest, config)
  end

  defp subtract(span, start, _rest, config), do: fragment(span, start, span.byte_end, config)

  defp fragment(_span, start, stop, _config) when start >= stop, do: []

  defp fragment(span, start, stop, _config)
       when start == span.byte_start and stop == span.byte_end, do: [span]

  defp fragment(span, start, stop, config) do
    # A shortened mask must not reveal a new suffix. Never send partial
    # input to a callback or compute a hash of a different value.
    operator =
      case config.type do
        :mask when stop < span.byte_end -> Map.put(config, :keep_last, 0)
        type when type in [:custom, :hash] -> %{type: :replace}
        _ -> config
      end

    [
      %{
        span
        | start: start,
          end: stop,
          byte_start: start,
          byte_end: stop,
          char_start: nil,
          char_end: nil,
          value: nil
      }
      |> Map.put(:coverage_operator, operator)
    ]
  end

  # A policy such as :none or :presidio_like can leave overlapping results.
  # Resolve those before running any callbacks or advancing the source cursor.
  def resolve(spans, operators, strategy) do
    spans
    |> Enum.sort_by(&{&1.byte_start, -&1.byte_end, -(&1.score || 1.0), &1.entity})
    |> resolve_groups(operators, strategy, [])
  end

  defp resolve_groups([], _operators, _strategy, acc), do: {:ok, Enum.reverse(acc)}

  defp resolve_groups([first | rest], operators, strategy, acc) do
    {group, stop, remaining} = take_group(rest, first.byte_end, [first])

    with {:ok, resolved} <- resolve_group(group, stop, operators, strategy) do
      resolve_groups(remaining, operators, strategy, Enum.reverse(resolved, acc))
    end
  end

  defp take_group([span | rest], stop, acc) when span.byte_start < stop,
    do: take_group(rest, max(stop, span.byte_end), [span | acc])

  defp take_group(rest, stop, acc), do: {Enum.reverse(acc), stop, rest}

  defp resolve_group([single], _stop, _operators, _strategy), do: {:ok, [single]}

  defp resolve_group([first | _] = group, stop, operators, strategy) do
    configs = group |> Enum.map(&operator_for(&1, operators)) |> Enum.uniq()
    full? = Enum.all?(configs, &(&1.type in [:replace, :redact]))

    cond do
      strategy != :implicit and not full? ->
        overlap_error()

      # Never reapply analyzer filtering to caller-supplied results. A nested
      # domain, for example, must not discard the name that encloses it.
      first.byte_end == stop ->
        metadata = Map.put_new(first.metadata || %{}, :conflict_policy, :prefer_longer)
        {:ok, [%{first | metadata: metadata}]}

      full? ->
        {:ok, [merge(group, configs, operators)]}

      true ->
        {:ok, cover_crossings(group, first.byte_start, stop, fallback(configs, operators))}
    end
  end

  defp overlap_error do
    {:error,
     Error.new(:invalid_operator_option, field: :conflict_strategy, reason: :overlapping_spans)}
  end

  # Keep operators on their original spans. Cover the remaining bytes of
  # this connected group without passing fragments to masks or callbacks.
  defp cover_crossings(group, start, stop, operator) do
    {covered, cursor} =
      group
      |> Conflict.select_crossing_spans()
      |> Enum.reduce({[], start}, fn span, {acc, cursor} ->
        {[span | fill_gap(acc, cursor, span.byte_start, operator)], span.byte_end}
      end)

    covered |> fill_gap(cursor, stop, operator) |> Enum.reverse()
  end

  defp fill_gap(acc, pos, pos, _operator), do: acc

  defp fill_gap(acc, first, last, operator) do
    gap = %{
      entity: :redacted,
      start: first,
      end: last,
      byte_start: first,
      byte_end: last,
      value: nil,
      coverage_operator: operator,
      metadata: %{conflict_policy: :union}
    }

    [gap | acc]
  end

  # Preserve round trips when the entire group shares a vault operator.
  defp fallback([%{type: :pseudonymize} = config], _operators), do: config

  defp fallback(configs, operators) do
    cond do
      Enum.any?(configs, &(&1.type == :redact)) -> %{type: :redact}
      operators.default.type == :replace -> operators.default
      true -> %{type: :replace}
    end
  end

  defp merge([first | rest], configs, operators) do
    merged = Enum.reduce(rest, first, &extend/2)

    if Enum.any?(configs, &(&1.type == :redact)) or
         operator_for(merged, operators).type != :replace do
      Map.put(merged, :coverage_operator, fallback(configs, operators))
    else
      merged
    end
  end

  defp extend(span, previous) when span.byte_end <= previous.byte_end, do: previous

  defp extend(span, previous) do
    %{
      previous
      | entity: if(previous.entity == span.entity, do: span.entity, else: :redacted),
        end: span.byte_end,
        byte_end: span.byte_end,
        value: nil,
        source_entity: nil,
        metadata: %{merged: true, conflict_policy: :union}
    }
  end
end
