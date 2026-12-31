defmodule Obscura.Eval.Metrics.Overlap do
  @moduledoc false

  alias Obscura.Eval.Metrics.SpanMatching
  alias Obscura.Eval.Metrics.Statistics

  def score_iou(expected, predicted, opts) do
    threshold = Keyword.get(opts, :iou_threshold, 0.9)

    {matches, wrong_entities, false_negatives, used_predictions} =
      Enum.reduce(expected, {[], [], [], MapSet.new()}, fn expected_span,
                                                           {matches_acc, wrong_acc, fn_acc,
                                                            used_acc} ->
        score_iou_span(
          expected_span,
          predicted,
          threshold,
          {matches_acc, wrong_acc, fn_acc, used_acc}
        )
      end)

    false_positives =
      Enum.reject(predicted, fn prediction ->
        MapSet.member?(used_predictions, prediction_key(prediction))
      end)

    counts = %{
      iou_threshold: threshold,
      true_positives: length(matches),
      false_positives: length(false_positives),
      false_negatives: length(false_negatives),
      wrong_entity_type: length(wrong_entities),
      total_supported_expected_spans: length(expected),
      total_predicted_spans: length(predicted),
      examples: %{
        false_positives: Enum.take(false_positives, 10),
        false_negatives: Enum.take(false_negatives, 10),
        wrong_entity_type: Enum.take(wrong_entities, 10)
      }
    }

    Map.merge(counts, Statistics.ratios(counts))
  end

  def span_normalization(expected, predicted, opts) do
    case Keyword.get(opts, :sample_text) do
      text when is_binary(text) and text != "" ->
        skip_words = Keyword.get(opts, :span_skip_words, default_span_skip_words())
        normalized_expected = merge_adjacent_spans(expected, text, skip_words)
        normalized_predicted = merge_adjacent_spans(predicted, text, skip_words)

        %{
          mode: :skip_word_adjacent,
          skip_words: skip_words,
          expected_merge_count: normalized_expected.merge_count,
          predicted_merge_count: normalized_predicted.merge_count,
          span_iou: score_iou(normalized_expected.spans, normalized_predicted.spans, opts)
        }

      _missing ->
        %{
          mode: :unavailable,
          reason: :missing_sample_text,
          expected_merge_count: 0,
          predicted_merge_count: 0,
          span_iou: score_iou(expected, predicted, opts)
        }
    end
  end

  defp default_span_skip_words, do: ~w[and at de del in la of the]

  defp merge_adjacent_spans(spans, text, skip_words) do
    sorted = Enum.sort_by(spans, &{Map.get(&1, :entity), Map.get(&1, :byte_start, 0)})

    {merged, merge_count} =
      Enum.reduce(sorted, {[], 0}, fn span, {acc, count} ->
        merge_adjacent_span(acc, count, span, text, skip_words)
      end)

    %{spans: Enum.reverse(merged), merge_count: merge_count}
  end

  defp merge_adjacent_span([previous | rest] = acc, count, span, text, skip_words) do
    if mergeable_adjacent_span?(previous, span, text, skip_words) do
      {[merge_spans(previous, span, text) | rest], count + 1}
    else
      {[span | acc], count}
    end
  end

  defp merge_adjacent_span([], count, span, _text, _skip_words), do: {[span], count}

  defp merge_spans(previous, span, text) do
    previous
    |> Map.put(:byte_end, Map.fetch!(span, :byte_end))
    |> Map.put(
      :text,
      merged_span_text(text, Map.fetch!(previous, :byte_start), Map.fetch!(span, :byte_end))
    )
  end

  defp mergeable_adjacent_span?(left, right, text, skip_words) do
    Map.get(left, :entity) == Map.get(right, :entity) and
      Map.fetch!(left, :byte_end) <= Map.fetch!(right, :byte_start) and
      skip_word_separator?(
        text,
        Map.fetch!(left, :byte_end),
        Map.fetch!(right, :byte_start),
        skip_words
      )
  end

  defp skip_word_separator?(text, start_byte, end_byte, skip_words) do
    separator =
      text
      |> binary_part(start_byte, end_byte - start_byte)
      |> String.downcase()
      |> String.trim()

    separator == "" or
      Regex.match?(~r/^[\s,.\-:;()]+$/u, separator) or
      separator
      |> String.split(~r/[\s,.\-:;()]+/u, trim: true)
      |> Enum.all?(&(&1 in skip_words))
  end

  defp merged_span_text(text, start_byte, end_byte),
    do: binary_part(text, start_byte, end_byte - start_byte)

  defp score_iou_span(expected_span, predicted, threshold, acc) do
    {matches_acc, wrong_acc, fn_acc, used_acc} = acc
    unused_predictions = unused_predictions(predicted, used_acc)

    expected_span
    |> best_iou_match(unused_predictions, true)
    |> case do
      {prediction, iou_score} when iou_score >= threshold ->
        {[{expected_span, prediction, iou_score} | matches_acc], wrong_acc, fn_acc,
         MapSet.put(used_acc, prediction_key(prediction))}

      _no_same_entity ->
        score_wrong_iou_span(expected_span, unused_predictions, threshold, acc)
    end
  end

  defp score_wrong_iou_span(expected_span, unused_predictions, threshold, acc) do
    {matches_acc, wrong_acc, fn_acc, used_acc} = acc

    expected_span
    |> best_iou_match(unused_predictions, false)
    |> case do
      {prediction, iou_score} when iou_score >= threshold ->
        {matches_acc, [{expected_span, prediction, iou_score} | wrong_acc], fn_acc,
         MapSet.put(used_acc, prediction_key(prediction))}

      _no_match ->
        {matches_acc, wrong_acc, [expected_span | fn_acc], used_acc}
    end
  end

  defp unused_predictions(predicted, used) do
    Enum.reject(predicted, &MapSet.member?(used, prediction_key(&1)))
  end

  defp best_iou_match(expected, predicted, same_entity?) do
    predicted
    |> Enum.filter(fn prediction ->
      same_entity? == (Map.get(expected, :entity) == Map.get(prediction, :entity))
    end)
    |> Enum.map(fn prediction -> {prediction, SpanMatching.iou(expected, prediction)} end)
    |> Enum.max_by(fn {_prediction, iou_score} -> iou_score end, fn -> nil end)
  end

  defp prediction_key(prediction) do
    {Map.get(prediction, :entity), Map.get(prediction, :byte_start),
     Map.get(prediction, :byte_end)}
  end
end
