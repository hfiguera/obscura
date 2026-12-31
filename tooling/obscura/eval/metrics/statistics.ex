defmodule Obscura.Eval.Metrics.Statistics do
  @moduledoc false

  def exact_metrics(
        %{total_supported_expected_spans: expected, total_predicted_spans: predicted} = counts
      ),
      do: exact_metrics(counts, expected, predicted)

  def exact_metrics(%{support_count: expected, prediction_count: predicted} = counts),
    do: exact_metrics(counts, expected, predicted)

  defp exact_metrics(counts, expected, predicted) do
    # Only exact matches consume a prediction and an annotation in strict scoring.
    # Use pooled totals so that diagnostic buckets never change the denominators.
    tp = counts.true_positives

    strict = %{
      true_positives: tp,
      false_positives: predicted - tp,
      false_negatives: expected - tp,
      precision: divide(tp, predicted),
      recall: divide(tp, expected),
      f1: divide(2 * tp, predicted + expected),
      f2: divide(5 * tp, predicted + 4 * expected)
    }

    counts
    |> Map.merge(ratios(counts))
    |> Map.put(:strict, strict)
  end

  @doc """
  Returns compatibility precision, recall, F1, and F2 for count maps.
  """
  @spec ratios(map()) :: map()
  def ratios(counts) when is_map(counts) do
    tp = Map.get(counts, :true_positives, 0)
    fp = Map.get(counts, :false_positives, 0)
    fn_count = Map.get(counts, :false_negatives, 0)

    precision = divide(tp, tp + fp)
    recall = divide(tp, tp + fn_count)

    %{
      precision: precision,
      recall: recall,
      f1: f_score(precision, recall, 1),
      f2: f_score(precision, recall, 2)
    }
  end

  def latency_summary([]), do: %{mean_ms: 0.0, p50_ms: 0.0, p95_ms: 0.0, max_ms: 0.0}

  def latency_summary(values) do
    sorted = Enum.sort(values)

    {sum, count} =
      Enum.reduce(values, {0.0, 0}, fn value, {sum, count} -> {sum + value, count + 1} end)

    %{
      mean_ms: sum / count,
      p50_ms: percentile(sorted, 0.50),
      p95_ms: percentile(sorted, 0.95),
      max_ms: List.last(sorted)
    }
  end

  defp percentile(sorted, percentile) do
    index =
      ((length(sorted) - 1) * percentile)
      |> Float.ceil()
      |> trunc()

    Enum.at(sorted, index)
  end

  defp divide(_numerator, 0), do: nil
  defp divide(numerator, denominator), do: numerator / denominator

  defp f_score(precision, recall, beta) do
    cond do
      is_nil(precision) or is_nil(recall) ->
        nil

      precision == 0.0 and recall == 0.0 ->
        0.0

      true ->
        beta_squared = beta * beta
        denominator = beta_squared * precision + recall

        if denominator == 0.0 do
          0.0
        else
          (1 + beta_squared) * precision * recall / denominator
        end
    end
  end
end
