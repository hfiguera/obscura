defmodule Obscura.Eval.Metrics.SpanMatching do
  @moduledoc false

  alias Obscura.Eval.Metrics.Statistics

  @doc """
  Calculates byte-based intersection-over-union for two spans.
  """
  @spec iou(map(), map()) :: float()
  def iou(expected, predicted) do
    expected_start = Map.fetch!(expected, :byte_start)
    expected_end = Map.fetch!(expected, :byte_end)
    predicted_start = Map.fetch!(predicted, :byte_start)
    predicted_end = Map.fetch!(predicted, :byte_end)

    intersection = max(0, min(expected_end, predicted_end) - max(expected_start, predicted_start))
    union = max(expected_end, predicted_end) - min(expected_start, predicted_start)

    if union == 0, do: 0.0, else: intersection / union
  end

  @doc false
  def match_spans(expected, predicted) do
    {true_positives, remaining_expected, remaining_predicted} =
      match_exact(expected, predicted, [])

    {offset_mismatches, remaining_expected, remaining_predicted} =
      match_offset_mismatch(remaining_expected, remaining_predicted, [])

    {wrong_entity_type, remaining_expected, remaining_predicted} =
      match_wrong_entity(remaining_expected, remaining_predicted, [])

    {true_positives, offset_mismatches, wrong_entity_type, remaining_expected,
     remaining_predicted}
  end

  defp match_exact(expected, predicted, matched) do
    Enum.reduce(expected, {matched, [], predicted}, fn expected_span,
                                                       {matched_acc, expected_acc, predicted_acc} ->
      case Enum.find_index(predicted_acc, &exact_match?(expected_span, &1)) do
        nil ->
          {matched_acc, [expected_span | expected_acc], predicted_acc}

        index ->
          {prediction, new_predicted_acc} = List.pop_at(predicted_acc, index)
          {[{expected_span, prediction} | matched_acc], expected_acc, new_predicted_acc}
      end
    end)
    |> then(fn {matched_acc, expected_acc, predicted_acc} ->
      {Enum.reverse(matched_acc), Enum.reverse(expected_acc), predicted_acc}
    end)
  end

  defp match_wrong_entity(expected, predicted, matched) do
    Enum.reduce(expected, {matched, [], predicted}, fn expected_span,
                                                       {matched_acc, expected_acc, predicted_acc} ->
      case Enum.find_index(predicted_acc, &wrong_entity_match?(expected_span, &1)) do
        nil ->
          {matched_acc, [expected_span | expected_acc], predicted_acc}

        index ->
          {prediction, new_predicted_acc} = List.pop_at(predicted_acc, index)
          {[{expected_span, prediction} | matched_acc], expected_acc, new_predicted_acc}
      end
    end)
    |> then(fn {matched_acc, expected_acc, predicted_acc} ->
      {Enum.reverse(matched_acc), Enum.reverse(expected_acc), predicted_acc}
    end)
  end

  defp match_offset_mismatch(expected, predicted, matched) do
    Enum.reduce(expected, {matched, [], predicted}, fn expected_span,
                                                       {matched_acc, expected_acc, predicted_acc} ->
      case Enum.find_index(predicted_acc, &offset_mismatch?(&1, expected_span)) do
        nil ->
          {matched_acc, [expected_span | expected_acc], predicted_acc}

        index ->
          {prediction, new_predicted_acc} = List.pop_at(predicted_acc, index)
          {[{expected_span, prediction} | matched_acc], expected_acc, new_predicted_acc}
      end
    end)
    |> then(fn {matched_acc, expected_acc, predicted_acc} ->
      {Enum.reverse(matched_acc), Enum.reverse(expected_acc), predicted_acc}
    end)
  end

  defp exact_match?(expected, predicted) do
    Map.get(expected, :entity) == Map.get(predicted, :entity) and
      Map.get(expected, :byte_start) == Map.get(predicted, :byte_start) and
      Map.get(expected, :byte_end) == Map.get(predicted, :byte_end)
  end

  defp wrong_entity_match?(expected, predicted) do
    Map.get(expected, :entity) != Map.get(predicted, :entity) and iou(expected, predicted) > 0.0
  end

  defp offset_mismatch?(predicted, expected) do
    Map.get(expected, :entity) == Map.get(predicted, :entity) and
      iou(expected, predicted) > 0.0 and
      not exact_match?(expected, predicted)
  end

  def per_entity_metrics(expected, predicted) do
    entities =
      (Enum.map(expected, &Map.fetch!(&1, :entity)) ++
         Enum.map(predicted, &Map.fetch!(&1, :entity)))
      |> Enum.uniq()
      |> Enum.sort()

    Map.new(entities, fn entity ->
      expected_for_entity = Enum.filter(expected, &(Map.fetch!(&1, :entity) == entity))
      predicted_for_entity = Enum.filter(predicted, &(Map.fetch!(&1, :entity) == entity))
      metrics = score_entity(expected_for_entity, predicted_for_entity)
      {entity, metrics}
    end)
  end

  defp score_entity(expected, predicted) do
    {matches, remaining_expected, remaining_predicted} = match_exact(expected, predicted, [])

    {offset_mismatches, remaining_expected, remaining_predicted} =
      match_offset_mismatch(remaining_expected, remaining_predicted, [])

    counts = %{
      support_count: length(expected),
      prediction_count: length(predicted),
      true_positives: length(matches),
      false_positives: length(remaining_predicted),
      false_negatives: length(remaining_expected),
      offset_mismatches: length(offset_mismatches),
      wrong_entity_type: 0
    }

    Map.merge(counts, Statistics.ratios(counts))
  end
end
