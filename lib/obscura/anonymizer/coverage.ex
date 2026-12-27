defmodule Obscura.Anonymizer.Coverage do
  @moduledoc false

  alias Obscura.Anonymizer.Error
  alias Obscura.Conflict

  # Keep accepted candidates until we know which operators actually overlap.
  # Otherwise a structured identifier can discard the rest of a model span.
  def analyzer_options(analyze_opts, anonymize_opts) do
    operators = Keyword.get(anonymize_opts, :operators, %{})

    if is_map(operators) and Map.get(operators, :conflict_policy) in [nil, :none, false] do
      Keyword.put_new(analyze_opts, :conflict_strategy, :none)
    else
      analyze_opts
    end
  end

  def operator_for(%{coverage_operator: operator}, _operators), do: operator
  def operator_for(span, operators), do: Map.get(operators, span.entity, operators.default)

  # A policy such as :none or :presidio_like can leave overlapping results.
  # Resolve those before running any callbacks or advancing the source cursor.
  def resolve(spans, operators, strategy) do
    spans
    |> Enum.sort_by(&{&1.byte_start, -&1.byte_end, -(&1.score || 1.0), &1.entity})
    |> resolve_groups(operators, strategy, [])
  end

  defp resolve_groups([], _operators, _strategy, acc), do: {:ok, Enum.reverse(acc)}

  defp resolve_groups([first | rest], operators, strategy, acc) do
    {group, remaining} = take_group(rest, first.byte_end, [first])

    with {:ok, resolved} <- resolve_group(group, operators, strategy) do
      resolve_groups(remaining, operators, strategy, Enum.reverse(resolved, acc))
    end
  end

  defp take_group([span | rest], stop, acc) when span.byte_start < stop,
    do: take_group(rest, max(stop, span.byte_end), [span | acc])

  defp take_group(rest, _stop, acc), do: {Enum.reverse(acc), rest}

  defp resolve_group([single], _operators, _strategy), do: {:ok, [single]}

  defp resolve_group(group, operators, strategy) do
    types = Enum.map(group, &operator_for(&1, operators).type)

    cond do
      Enum.all?(types, &(&1 in [:replace, :redact])) ->
        {:ok, [merge(group, types, operators)]}

      strategy == :implicit ->
        # Preserve structured precedence and original boundaries for masks,
        # hashes, pseudonyms and custom operators.
        {:ok, group |> Conflict.resolve(:default) |> Conflict.resolve(:aggressive)}

      true ->
        {:error,
         Error.new(:invalid_operator_option,
           field: :conflict_strategy,
           reason: :overlapping_spans
         )}
    end
  end

  defp merge([first | rest], types, operators) do
    merged = Enum.reduce(rest, first, &extend/2)

    cond do
      merged.byte_end == first.byte_end ->
        %{first | metadata: Map.put_new(first.metadata || %{}, :conflict_policy, :prefer_longer)}

      :redact in types ->
        Map.put(merged, :coverage_operator, %{type: :redact})

      operator_for(merged, operators).type == :replace ->
        merged

      true ->
        # A synthetic mixed-entity span must never invoke a partial default.
        operator =
          if operators.default.type == :replace, do: operators.default, else: %{type: :replace}

        Map.put(merged, :coverage_operator, operator)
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
