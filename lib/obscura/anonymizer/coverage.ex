defmodule Obscura.Anonymizer.Coverage do
  @moduledoc false

  alias Obscura.Anonymizer.Error
  alias Obscura.Conflict
  alias Obscura.Internal.CoverageSpan

  # Keep accepted candidates until we know which operators actually overlap.
  # Otherwise a structured identifier can discard the rest of a model span.
  def analyzer_options(analyze_opts, anonymize_opts) do
    operators = Keyword.get(anonymize_opts, :operators, %{})

    cond do
      not is_map(operators) ->
        analyze_opts

      Enum.any?(operators, fn {_, op} -> match?(%{type: type} when type != :replace, op) end) ->
        Keyword.put(analyze_opts, :conflict_strategy, :none)

      Map.get(operators, :conflict_policy) in [nil, :none, false] ->
        Keyword.put_new(analyze_opts, :conflict_strategy, :none)

      true ->
        analyze_opts
    end
  end

  def operator_for(%{coverage_operator: operator}, _operators), do: operator
  def operator_for(span, operators), do: Map.get(operators, span.entity, operators.default)

  # Independent detections keep their operators. Only otherwise unowned
  # bytes get a hard-coded irreversible replacement, even under a raw default.
  def protect(resolved, []), do: resolved

  def protect(resolved, coverage) do
    preserve(Enum.sort_by(resolved, & &1.byte_start), CoverageSpan.union(coverage))
  end

  # A privacy cut can change the winner of a length comparison. Keep the
  # original winners' coverage without running their operators on fragments.
  # Both selections are sorted and internally disjoint.
  def preserve(winners, original), do: winners ++ missing(original, winners, [])

  defp missing([], _, acc), do: acc

  defp missing([span | rest], [], acc) do
    missing(rest, [], fill_gap(acc, span.byte_start, span.byte_end, %{type: :replace}))
  end

  defp missing([span | rest] = required, [winner | tail] = winners, acc) do
    cond do
      winner.byte_end <= span.byte_start ->
        missing(required, tail, acc)

      winner.byte_start >= span.byte_end ->
        missing(rest, winners, fill_gap(acc, span.byte_start, span.byte_end, %{type: :replace}))

      true ->
        stop = max(span.byte_start, winner.byte_start)
        acc = fill_gap(acc, span.byte_start, stop, %{type: :replace})

        if winner.byte_end >= span.byte_end do
          missing(rest, winners, acc)
        else
          missing([%{span | byte_start: winner.byte_end} | rest], tail, acc)
        end
    end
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
