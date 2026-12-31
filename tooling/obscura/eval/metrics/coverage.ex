defmodule Obscura.Eval.Metrics.Coverage do
  @moduledoc false

  # Only measured runs can support a coverage claim. Prediction-only rows and
  # empty selections must not turn into a report of zero uncovered documents.
  def put_summary(metrics, []), do: metrics

  def put_summary(metrics, rows) do
    if Enum.all?(rows, &is_map(&1.redaction_coverage)) do
      counts = rows |> Enum.map(& &1.redaction_coverage) |> Enum.reduce(&merge/2)
      Map.put(metrics, :redaction_coverage, summarize(counts))
    else
      metrics
    end
  end

  defp merge(left, right) do
    Map.merge(left, right, fn
      :per_entity, a, b -> Map.merge(a, b, fn _, x, y -> Map.merge(x, y, &sum/3) end)
      :total, a, b -> Map.merge(a, b, &sum/3)
      _, a, b -> a + b
    end)
  end

  defp sum(_key, a, b), do: a + b

  def summarize(counts) do
    covered = counts.annotated_bytes - counts.uncovered_bytes

    Map.merge(counts, %{
      covered_bytes: covered,
      annotated_byte_coverage: ratio(covered, counts.annotated_bytes),
      fully_covered_rate: ratio(counts.total.fully_covered, counts.total.total),
      document_gap_rate: ratio(counts.documents_with_uncovered_pii, counts.documents),
      over_redaction_rate: ratio(counts.replaced_bytes_outside_annotations, counts.replaced_bytes)
    })
  end

  defp ratio(_n, 0), do: nil
  defp ratio(n, d), do: n / d
end
