defmodule Obscura.Eval.RedactionCoverage do
  @moduledoc """
  Measures how much annotated text the public redaction pipeline replaces.

  Coverage is independent of the predicted label. Only the default replacement
  policy is benchmarked, since a mask or a custom operator may retain source
  bytes. Reports contain aggregates only.
  """

  alias Obscura.Anonymizer.Result
  alias Obscura.Profile.Runtime

  @counts %{total: 0, fully_covered: 0, partially_covered: 0, exposed: 0}
  @empty %{
    documents: 0,
    documents_with_uncovered_pii: 0,
    replaced_bytes: 0,
    replaced_bytes_outside_annotations: 0,
    total: @counts,
    per_entity: %{}
  }

  @doc """
  Runs a prepared profile on validated samples. Every annotation counts,
  including entities outside the profile's default detection scope.
  """
  @spec run([map()], Runtime.t()) :: {:ok, map()} | {:error, atom()}
  def run(samples, %Runtime{} = runtime) do
    Enum.reduce_while(samples, {:ok, @empty}, fn sample, {:ok, acc} ->
      case Obscura.redact(sample.text, profile: runtime, include_text: false, telemetry: false) do
        {:ok, %Result{status: :ran, items: items}} ->
          {:cont, {:ok, add_document(acc, sample.spans, items)}}

        {:error, _reason} ->
          {:halt, {:error, :redaction_failed}}
      end
    end)
  end

  @doc false
  def score(spans, items), do: add_document(@empty, spans, items)

  @doc """
  Sums a fixed subset of gold entity counts without changing recognition.
  """
  def subset(report, entities) do
    report.per_entity
    |> Map.take(entities)
    |> Enum.reduce(@counts, fn {_entity, counts}, acc ->
      Map.merge(acc, counts, fn _key, a, b -> a + b end)
    end)
  end

  defp add_document(acc, spans, items) do
    ranges = union(items, &replacement_range/1)
    gold = union(spans, &{&1.byte_start, &1.byte_end})
    replaced = Enum.reduce(ranges, 0, fn {first, last}, n -> n + last - first end)
    inside = Enum.reduce(gold, 0, &(covered_bytes(&1, ranges) + &2))

    {total, per_entity} =
      Enum.reduce(spans, {acc.total, acc.per_entity}, fn span, {total, entities} ->
        bucket = classify(span, ranges)
        counts = increment(Map.get(entities, span.entity, @counts), bucket)
        {increment(total, bucket), Map.put(entities, span.entity, counts)}
      end)

    missed =
      total.exposed > acc.total.exposed or total.partially_covered > acc.total.partially_covered

    %{
      documents: acc.documents + 1,
      documents_with_uncovered_pii: acc.documents_with_uncovered_pii + if(missed, do: 1, else: 0),
      replaced_bytes: acc.replaced_bytes + replaced,
      replaced_bytes_outside_annotations:
        acc.replaced_bytes_outside_annotations + replaced - inside,
      total: total,
      per_entity: per_entity
    }
  end

  defp increment(counts, bucket) do
    counts
    |> Map.update!(:total, &(&1 + 1))
    |> Map.update!(bucket, &(&1 + 1))
  end

  defp replacement_range(%{operator: :replace, source_byte_start: first, source_byte_end: last}),
    do: {first, last}

  defp replacement_range(_item), do: raise(ArgumentError, "expected a replacement item")

  defp classify(%{byte_start: first, byte_end: last}, ranges) when first < last do
    case covered_bytes({first, last}, ranges) do
      0 -> :exposed
      n when n == last - first -> :fully_covered
      _ -> :partially_covered
    end
  end

  defp covered_bytes({first, last}, ranges) do
    Enum.reduce(ranges, 0, fn {a, b}, n -> n + max(0, min(last, b) - max(first, a)) end)
  end

  # Merge overlapping and adjacent half-open intervals once per document.
  defp union(spans, to_range) do
    spans
    |> Enum.map(to_range)
    |> Enum.sort()
    |> Enum.reduce([], fn
      {a, b}, [{first, last} | rest] when a <= last -> [{first, max(last, b)} | rest]
      range, acc -> [range | acc]
    end)
  end
end
