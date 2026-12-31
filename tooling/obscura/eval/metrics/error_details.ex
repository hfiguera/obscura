defmodule Obscura.Eval.Metrics.ErrorDetails do
  @moduledoc false

  alias Obscura.Eval.Metrics.ErrorAnalysis
  alias Obscura.Eval.Metrics.SpanMatching

  def actionable_errors(false_positives, false_negatives, offset_mismatches, wrong_entity_type) do
    %{
      top_false_positive_tokens_by_model_label:
        actionable_span_rows(false_positives, :model_label),
      top_false_negative_tokens_by_expected_entity:
        actionable_span_rows(false_negatives, :entity),
      location_false_positives_by_model_label:
        false_positives
        |> Enum.filter(&location_model_label_false_positive?/1)
        |> actionable_span_rows(:model_label),
      location_false_negatives_by_template_context:
        false_negatives
        |> Enum.filter(&(Map.get(&1, :entity) == :location))
        |> actionable_span_rows(:template_context),
      organization_false_negatives_by_template_context:
        false_negatives
        |> Enum.filter(&(Map.get(&1, :entity) == :organization))
        |> actionable_span_rows(:template_context),
      offset_mismatch_rows: actionable_pair_rows(offset_mismatches),
      wrong_entity_type_rows: actionable_pair_rows(wrong_entity_type)
    }
  end

  defp location_model_label_false_positive?(span) do
    Map.get(span, :entity) == :location and
      ErrorAnalysis.base_model_label(ErrorAnalysis.span_model_label(span)) in [
        "GPE",
        "LOC",
        "FAC"
      ]
  end

  def model_errors(false_positives, false_negatives, offset_mismatches, wrong_entity_type) do
    false_positive_errors(false_positives) ++
      false_negative_errors(false_negatives) ++
      offset_mismatch_errors(offset_mismatches) ++
      wrong_entity_errors(wrong_entity_type)
  end

  defp false_positive_errors(spans) do
    Enum.map(spans, fn span ->
      metadata = Map.get(span, :metadata, %{}) || %{}

      model_error_row(:FP,
        annotation: "O",
        prediction: Map.get(span, :entity, :unknown),
        span: span,
        metadata: metadata,
        explanation: "#{Map.get(span, :entity, :unknown)} falsely detected"
      )
    end)
  end

  defp false_negative_errors(spans) do
    Enum.map(spans, fn span ->
      metadata = Map.get(span, :metadata, %{}) || %{}

      model_error_row(:FN,
        annotation: Map.get(span, :entity, :unknown),
        prediction: "O",
        span: span,
        metadata: metadata,
        explanation: "#{Map.get(span, :entity, :unknown)} not detected"
      )
    end)
  end

  defp offset_mismatch_errors(pairs) do
    Enum.map(pairs, fn {expected, predicted} ->
      metadata = Map.get(predicted, :metadata, %{}) || %{}
      iou_score = SpanMatching.iou(expected, predicted)

      model_error_row(:OffsetMismatch,
        annotation: Map.get(expected, :entity, :unknown),
        prediction: Map.get(predicted, :entity, :unknown),
        span: predicted,
        metadata: metadata,
        iou: iou_score,
        explanation: "same entity with low exact-span alignment; iou=#{format_iou(iou_score)}"
      )
    end)
  end

  defp wrong_entity_errors(pairs) do
    Enum.map(pairs, fn {expected, predicted} ->
      metadata = Map.get(predicted, :metadata, %{}) || %{}
      iou_score = SpanMatching.iou(expected, predicted)

      model_error_row(:WrongEntity,
        annotation: Map.get(expected, :entity, :unknown),
        prediction: Map.get(predicted, :entity, :unknown),
        span: predicted,
        metadata: metadata,
        iou: iou_score,
        explanation:
          "#{Map.get(expected, :entity, :unknown)} detected as #{Map.get(predicted, :entity, :unknown)}; iou=#{format_iou(iou_score)}"
      )
    end)
  end

  defp model_error_row(error_type, opts) do
    span = Keyword.fetch!(opts, :span)
    metadata = Keyword.fetch!(opts, :metadata)

    %{
      error_type: error_type,
      annotation: Keyword.fetch!(opts, :annotation),
      prediction: Keyword.fetch!(opts, :prediction),
      entity: Map.get(span, :entity, :unknown),
      model_label: Map.get(metadata, :model_label, Map.get(span, :source_entity, :none)),
      recognizer: Map.get(span, :recognizer, Map.get(metadata, :recognizer, :unknown)),
      token_shape: token_shape(span),
      sample_id: Map.get(metadata, :sample_id),
      template_id: Map.get(metadata, :template_id),
      score_bucket: score_bucket(span),
      context_state: context_state(metadata),
      boundary_state: boundary_state(metadata),
      parser_state: parser_state(metadata),
      conflict_state: conflict_state(metadata),
      iou: Keyword.get(opts, :iou, 0.0),
      explanation: Keyword.fetch!(opts, :explanation)
    }
  end

  defp parser_state(metadata) do
    cond do
      Map.has_key?(metadata, :phone_parser_acceptance) ->
        {:accepted, Map.fetch!(metadata, :phone_parser_acceptance)}

      Map.get(metadata, :validation) in [:ex_phone_number, "ex_phone_number"] ->
        :parser_validated

      Map.has_key?(metadata, :validation) ->
        Map.fetch!(metadata, :validation)

      true ->
        "n/a"
    end
  end

  defp conflict_state(metadata) do
    if Map.has_key?(metadata, :conflict_policy) do
      {Map.get(metadata, :conflict_policy), Map.get(metadata, :conflict_reason)}
    else
      "n/a"
    end
  end

  defp format_iou(value), do: :erlang.float_to_binary(value, decimals: 2)

  defp actionable_span_rows(spans, grouping) do
    spans
    |> Enum.group_by(&actionable_span_key(&1, grouping))
    |> Enum.map(fn {key, grouped} -> actionable_span_row(key, grouped) end)
    |> Enum.sort_by(fn row -> {-row.count, to_string(row.label), to_string(row.token_shape)} end)
    |> Enum.take(15)
  end

  defp actionable_pair_rows(pairs) do
    pairs
    |> Enum.map(fn {_expected, predicted} -> predicted end)
    |> actionable_span_rows(:model_label)
  end

  defp actionable_span_key(span, :model_label) do
    metadata = Map.get(span, :metadata, %{}) || %{}

    %{
      label: Map.get(metadata, :model_label, Map.get(span, :source_entity, :none)),
      source_label: source_label(span),
      entity: Map.get(span, :entity, :unknown),
      token_shape: token_shape(span),
      score_bucket: score_bucket(span),
      context_state: context_state(metadata),
      boundary_state: boundary_state(metadata)
    }
  end

  defp actionable_span_key(span, :entity) do
    metadata = Map.get(span, :metadata, %{}) || %{}

    %{
      label: Map.get(span, :entity, :unknown),
      source_label: source_label(span),
      entity: Map.get(span, :entity, :unknown),
      token_shape: token_shape(span),
      score_bucket: score_bucket(span),
      context_state: context_state(metadata),
      boundary_state: boundary_state(metadata)
    }
  end

  defp actionable_span_key(span, :template_context) do
    metadata = Map.get(span, :metadata, %{}) || %{}

    %{
      label: Map.get(span, :entity, :unknown),
      source_label: source_label(span),
      entity: Map.get(span, :entity, :unknown),
      token_shape: token_shape(span),
      score_bucket: score_bucket(span),
      context_state: context_state(metadata),
      boundary_state: boundary_state(metadata),
      template_id: Map.get(metadata, :template_id, :unknown)
    }
  end

  defp actionable_span_row(key, spans) do
    metadata = Enum.map(spans, &(Map.get(&1, :metadata, %{}) || %{}))

    key
    |> Map.put(:count, length(spans))
    |> Map.put(:sample_ids, metadata |> Enum.map(&Map.get(&1, :sample_id)) |> compact_top())
    |> Map.put(:template_ids, metadata |> Enum.map(&Map.get(&1, :template_id)) |> compact_top())
  end

  defp source_label(span) do
    metadata = Map.get(span, :metadata, %{}) || %{}

    Map.get(span, :source_entity, Map.get(metadata, :model_label, :none))
  end

  defp token_shape(span) do
    value = span |> normalize_span_text_keys() |> text_value()

    if is_binary(value) do
      value
      |> String.graphemes()
      |> Enum.map_join(&grapheme_shape/1)
      |> String.slice(0, 32)
    else
      "omitted:#{ErrorAnalysis.length_bucket(span)}"
    end
  end

  defp normalize_span_text_keys(span) do
    span
    |> normalize_string_key(:text, "text")
    |> normalize_string_key(:value, "value")
  end

  defp normalize_string_key(map, atom_key, string_key) do
    if Map.has_key?(map, atom_key) do
      map
    else
      case Map.fetch(map, string_key) do
        {:ok, value} -> Map.put(map, atom_key, value)
        :error -> map
      end
    end
  end

  defp text_value(span), do: Map.get(span, :text) || Map.get(span, :value)

  defp grapheme_shape(grapheme) do
    cond do
      Regex.match?(~r/^\p{L}$/u, grapheme) -> "A"
      Regex.match?(~r/^\p{N}$/u, grapheme) -> "9"
      grapheme =~ ~r/^\s$/u -> " "
      true -> grapheme
    end
  end

  defp score_bucket(span) do
    score =
      span
      |> Map.get(:metadata, %{})
      |> Kernel.||(%{})
      |> Map.get(:model_original_score, Map.get(span, :score))

    cond do
      not is_number(score) -> "n/a"
      score < 0.7 -> "<0.70"
      score < 0.8 -> "0.70-0.79"
      score < 0.9 -> "0.80-0.89"
      score < 0.95 -> "0.90-0.94"
      true -> "0.95-1.00"
    end
  end

  defp context_state(metadata) do
    cond do
      Map.get(metadata, :context_matched) == true -> :matched
      Map.get(metadata, :negative_context_matched) == true -> :negative
      Map.get(metadata, :weak_context_matched) == true -> :weak_only
      Map.get(metadata, :requires_context) == true -> :missing_required
      true -> :not_required
    end
  end

  defp boundary_state(metadata) do
    cond do
      Map.get(metadata, :model_boundary_normalized) == true -> :normalized
      Map.get(metadata, :model_boundary_adjusted) == true -> :aligned
      Map.has_key?(metadata, :model_boundary_adjusted) -> :not_adjusted
      true -> "n/a"
    end
  end

  defp compact_top(values) do
    values
    |> Enum.reject(&is_nil/1)
    |> Enum.frequencies()
    |> Enum.sort_by(fn {value, count} -> {-count, to_string(value)} end)
    |> Enum.take(5)
    |> Enum.map(fn {value, _count} -> value end)
  end
end
