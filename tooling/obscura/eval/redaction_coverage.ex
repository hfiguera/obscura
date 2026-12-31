defmodule Obscura.Eval.RedactionCoverage do
  @moduledoc """
  Measures how much annotated text the public redaction pipeline replaces.

  Coverage is independent of the predicted label. Only the default replacement
  policy is benchmarked, since a mask or a custom operator may retain source
  bytes. Reports contain aggregates only.
  """

  alias Obscura.Anonymizer.Result
  alias Obscura.Eval.Metrics
  alias Obscura.Eval.Metrics.Coverage
  alias Obscura.Profile.Runtime

  @counts %{total: 0, fully_covered: 0, partially_covered: 0, exposed: 0}
  @empty %{
    documents: 0,
    documents_with_uncovered_pii: 0,
    annotated_bytes: 0,
    uncovered_bytes: 0,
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
    |> case do
      {:ok, counts} -> {:ok, Coverage.summarize(counts)}
      error -> error
    end
  end

  @doc """
  Applies default replacements to the complete analyzer results after timing
  detection. Simplified predictions lack the additional coverage ranges.
  Only aggregate counts are retained. The gold-derived NLP adapter is excluded.
  """
  def run_samples(samples, profile, analyze) do
    samples
    |> Enum.reduce_while({:ok, []}, fn sample, {:ok, acc} ->
      with {:ok, row, results} <- analyze.(sample),
           {:ok, measured} <- measure(row, results, sample.text, profile) do
        {:cont, {:ok, [measured | acc]}}
      else
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, rows} -> {:ok, Enum.reverse(rows)}
      error -> error
    end
  end

  defp measure(row, _results, _text, :nlp), do: {:ok, row}

  defp measure(row, results, text, _profile) do
    case Obscura.anonymize(text, results, telemetry: false) do
      {:ok, %Result{status: :ran, items: items}} ->
        {:ok, Map.put(row, :redaction_coverage, score(row.expected, items))}

      {:error, _reason} ->
        {:error, :redaction_failed}
    end
  end

  @doc """
  Runs a separate analyzer pass restricted to a fixed entity list.

  Strict precision counts every prediction in the denominator. The compatibility
  metric tracks wrong labels and offset mismatches in separate buckets.
  """
  @spec precision([map()], Runtime.t(), [atom()]) :: {:ok, map()} | {:error, :analysis_failed}
  def precision(samples, %Runtime{} = runtime, entities) do
    opts = [profile: runtime, entities: entities, include_text: false, telemetry: false]

    counts = %{
      true_positives: 0,
      false_positives: 0,
      wrong_entity_type: 0,
      offset_mismatches: 0,
      total_predicted_spans: 0
    }

    samples
    |> Enum.reduce_while({:ok, counts}, fn sample, {:ok, acc} ->
      case Obscura.analyze(sample.text, opts) do
        {:ok, predictions} ->
          score =
            Metrics.score(sample.spans, predictions, runtime.profile,
              supported_entities: entities,
              sample_text: sample.text
            )

          totals = Map.merge(acc, Map.take(score, Map.keys(counts)), &sum/3)
          {:cont, {:ok, totals}}

        {:error, _reason} ->
          {:halt, {:error, :analysis_failed}}
      end
    end)
    |> precision_ratios()
  end

  defp precision_ratios({:error, _} = error), do: error

  defp precision_ratios({:ok, counts}) do
    strict =
      if counts.total_predicted_spans > 0,
        do: counts.true_positives / counts.total_predicted_spans

    {:ok,
     Map.merge(counts, %{
       strict_precision: strict,
       compatibility_precision: Metrics.ratios(counts).precision
     })}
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
      Map.merge(acc, counts, &sum/3)
    end)
  end

  defp sum(_key, a, b), do: a + b

  @doc false
  def byte_coverage(spans, items) do
    ranges = union(items, &replacement_range/1)
    gold = union(spans, &{&1.byte_start, &1.byte_end})
    replaced = Enum.reduce(ranges, 0, fn {first, last}, n -> n + last - first end)
    inside = Enum.reduce(gold, 0, &(covered_bytes(&1, ranges) + &2))

    annotated = Enum.reduce(gold, 0, fn {first, last}, n -> n + last - first end)

    %{
      spans: Enum.map(spans, &classify(&1, ranges)),
      annotated_bytes: annotated,
      uncovered_bytes: annotated - inside,
      replaced_bytes: replaced,
      replaced_bytes_outside_annotations: replaced - inside
    }
  end

  defp add_document(acc, spans, items) do
    bytes = byte_coverage(spans, items)

    {total, per_entity} =
      Enum.reduce(bytes.spans, {acc.total, acc.per_entity}, fn {span, bucket, _gap},
                                                               {total, entities} ->
        counts = increment(Map.get(entities, span.entity, @counts), bucket)
        {increment(total, bucket), Map.put(entities, span.entity, counts)}
      end)

    missed =
      total.exposed > acc.total.exposed or total.partially_covered > acc.total.partially_covered

    %{
      documents: acc.documents + 1,
      documents_with_uncovered_pii: acc.documents_with_uncovered_pii + if(missed, do: 1, else: 0),
      annotated_bytes: acc.annotated_bytes + bytes.annotated_bytes,
      uncovered_bytes: acc.uncovered_bytes + bytes.uncovered_bytes,
      replaced_bytes: acc.replaced_bytes + bytes.replaced_bytes,
      replaced_bytes_outside_annotations:
        acc.replaced_bytes_outside_annotations + bytes.replaced_bytes_outside_annotations,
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

  defp classify(%{byte_start: first, byte_end: last} = span, ranges) when first < last do
    case covered_bytes({first, last}, ranges) do
      0 -> {span, :exposed, last - first}
      n when n == last - first -> {span, :fully_covered, 0}
      n -> {span, :partially_covered, last - first - n}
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
