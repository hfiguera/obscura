defmodule Obscura.Anonymizer.Coverage do
  @moduledoc false

  # An explicit conflict policy or an operator that needs the original
  # entity boundary (mask, pseudonym, custom callback, etc.) takes precedence.
  def enabled?(opts) do
    operators = Keyword.get(opts, :operators, %{})

    is_map(operators) and not Keyword.has_key?(opts, :conflict_strategy) and
      not Map.has_key?(operators, :conflict_policy) and
      Enum.all?(operators, fn
        {:merge_whitespace, _} -> true
        {_, %{type: :replace}} -> true
        _ -> false
      end)
  end

  # Keep all accepted candidates until replacement. In particular the analyzer
  # normally drops an entire model span if it overlaps a structured identifier.
  def analyzer_options(analyze_opts, anonymize_opts) do
    if enabled?(anonymize_opts),
      do: Keyword.put(analyze_opts, :conflict_strategy, :none),
      else: analyze_opts
  end

  def merge(spans) do
    spans
    |> Enum.sort_by(&{&1.byte_start, -&1.byte_end, -(&1.score || 1.0), &1.entity})
    |> Enum.reduce([], &extend/2)
    |> Enum.reverse()
  end

  # The longest span at a given start comes first. A contained detection
  # (e.g. the domain of an email) must not change the enclosing placeholder.
  defp extend(span, [outer | rest]) when span.byte_end <= outer.byte_end do
    metadata = Map.put_new(outer.metadata || %{}, :conflict_policy, :prefer_longer)
    [%{outer | metadata: metadata} | rest]
  end

  defp extend(span, [previous | rest]) when span.byte_start < previous.byte_end do
    merged = %{
      previous
      | entity: if(previous.entity == span.entity, do: span.entity, else: :redacted),
        end: span.byte_end,
        byte_end: span.byte_end,
        value: nil,
        source_entity: nil,
        metadata: %{merged: true, conflict_policy: :union}
    }

    [merged | rest]
  end

  defp extend(span, acc), do: [span | acc]
end
