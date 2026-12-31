defmodule Obscura.Eval.Metrics.ErrorAnalysis do
  @moduledoc false

  def error_buckets(
        false_positives,
        false_negatives,
        offset_mismatches,
        wrong_entity_type,
        unsupported
      ) do
    %{
      false_positives: bucket_by_entity(false_positives, :false_positive),
      false_negatives: bucket_by_entity(false_negatives, :false_negative),
      offset_mismatches: bucket_pairs_by_entity(offset_mismatches, :offset_mismatch),
      wrong_entity_type: bucket_pairs_by_entity(wrong_entity_type, :wrong_entity_type),
      unsupported: bucket_by_entity(unsupported, :unsupported)
    }
  end

  defp bucket_by_entity(spans, error_type) do
    spans
    |> Enum.group_by(&Map.get(&1, :entity, :unknown))
    |> Map.new(fn {entity, entity_spans} ->
      {entity,
       %{
         count: length(entity_spans),
         likely_causes: likely_causes(entity_spans, error_type),
         examples: Enum.take(entity_spans, 5)
       }}
    end)
  end

  defp bucket_pairs_by_entity(pairs, error_type) do
    pairs
    |> Enum.group_by(fn {expected, _predicted} -> Map.get(expected, :entity, :unknown) end)
    |> Map.new(fn {entity, entity_pairs} ->
      {entity,
       %{
         count: length(entity_pairs),
         likely_causes: likely_causes(entity_pairs, error_type),
         examples: Enum.take(entity_pairs, 5)
       }}
    end)
  end

  defp likely_causes(items, error_type) do
    items
    |> Enum.map(&likely_cause(&1, error_type))
    |> Enum.frequencies()
  end

  defp likely_cause(span, :false_positive) when is_map(span) do
    metadata = Map.get(span, :metadata, %{}) || %{}
    entity = Map.get(span, :entity)

    cond do
      Map.has_key?(metadata, :model_label) and fragment_span?(span) ->
        :model_boundary_fragment

      Map.has_key?(metadata, :model_label) and entity in [:person, :location, :organization] ->
        :model_open_class_false_positive

      Map.has_key?(metadata, :model_label) ->
        :model_false_positive

      Map.get(span, :recognizer) in [:email, :phone, :url, :domain, :credit_card, :iban, :us_ssn] ->
        :structured_recognizer_false_positive

      true ->
        :false_positive
    end
  end

  defp likely_cause(span, :false_negative) when is_map(span) do
    case Map.get(span, :entity) do
      entity when entity in [:person, :location, :organization] -> :open_class_model_recall_gap
      :street_address -> :address_context_gap
      :date_time -> :date_time_pattern_gap
      :phone -> :phone_pattern_gap
      _entity -> :recognizer_recall_gap
    end
  end

  defp likely_cause({_expected, predicted}, :offset_mismatch) do
    metadata = Map.get(predicted, :metadata, %{}) || %{}

    if Map.has_key?(metadata, :model_label),
      do: :model_boundary_mismatch,
      else: :deterministic_boundary_mismatch
  end

  defp likely_cause({_expected, predicted}, :wrong_entity_type) do
    metadata = Map.get(predicted, :metadata, %{}) || %{}

    if Map.has_key?(metadata, :model_label),
      do: :model_label_confusion,
      else: :recognizer_label_confusion
  end

  defp likely_cause(_span, :unsupported), do: :profile_unsupported_entity

  defp fragment_span?(span) do
    byte_start = Map.get(span, :byte_start, Map.get(span, :start, 0))
    byte_end = Map.get(span, :byte_end, Map.get(span, :end, byte_start))

    byte_end - byte_start <= 2
  end

  def error_signatures(false_positives, false_negatives) do
    %{
      false_positives: signature_rows(false_positives, :false_positive),
      false_negatives: signature_rows(false_negatives, :false_negative)
    }
  end

  def model_label_errors(
        false_positives,
        false_negatives,
        offset_mismatches,
        wrong_entity_type
      ) do
    %{
      false_positives:
        spans_by_model_label(false_positives, [:entity, :recognizer, :template_id]),
      false_negatives: spans_by_entity(false_negatives),
      offset_mismatches:
        pairs_by_prediction_model_label(offset_mismatches, [:entity, :template_id]),
      wrong_entity_type:
        pairs_by_prediction_model_label(wrong_entity_type, [:entity, :template_id])
    }
  end

  defp spans_by_model_label(spans, extra_keys) do
    spans
    |> Enum.filter(&model_labeled?/1)
    |> Enum.group_by(&span_model_label/1)
    |> Map.new(fn {model_label, grouped} ->
      {model_label, error_group(model_label, grouped, extra_keys)}
    end)
  end

  defp spans_by_entity(spans) do
    spans
    |> Enum.group_by(&Map.get(&1, :entity, :unknown))
    |> Map.new(fn {entity, grouped} ->
      {entity, error_group(entity, grouped, [:template_id])}
    end)
  end

  defp pairs_by_prediction_model_label(pairs, extra_keys) do
    pairs
    |> Enum.filter(fn {_expected, predicted} -> model_labeled?(predicted) end)
    |> Enum.group_by(fn {_expected, predicted} -> span_model_label(predicted) end)
    |> Map.new(fn {model_label, grouped} ->
      prediction_spans = Enum.map(grouped, fn {_expected, predicted} -> predicted end)
      {model_label, error_group(model_label, prediction_spans, extra_keys)}
    end)
  end

  defp error_group(label, spans, extra_keys) do
    %{
      label: label,
      count: length(spans),
      entities:
        spans
        |> Enum.map(&Map.get(&1, :entity, :unknown))
        |> Enum.frequencies(),
      templates:
        spans
        |> Enum.map(&(Map.get(&1, :metadata, %{}) || %{}))
        |> Enum.map(&Map.get(&1, :template_id))
        |> Enum.reject(&is_nil/1)
        |> Enum.frequencies()
        |> Enum.sort_by(fn {template_id, count} -> {-count, to_string(template_id)} end)
        |> Enum.take(5)
        |> Map.new(),
      examples:
        spans
        |> Enum.map(&Map.take(&1, [:entity, :source_entity, :recognizer, :metadata]))
        |> Enum.take(5)
    }
    |> Map.merge(extra_group_fields(spans, extra_keys))
  end

  defp extra_group_fields(spans, extra_keys) do
    extra_keys
    |> Enum.reject(&(&1 in [:template_id]))
    |> Map.new(fn key ->
      {key,
       spans
       |> Enum.map(&Map.get(&1, key, :unknown))
       |> Enum.frequencies()}
    end)
  end

  defp model_labeled?(span), do: span_model_label(span) != :none

  def span_model_label(span) do
    span
    |> Map.get(:metadata, %{})
    |> Kernel.||(%{})
    |> Map.get(:model_label, :none)
  end

  def base_model_label(label) when is_binary(label),
    do: String.replace(label, ~r/^(B|I|E|S)-/, "")

  def base_model_label(label), do: label

  defp signature_rows(spans, error_type) do
    spans
    |> Enum.group_by(&signature_key(&1, error_type))
    |> Enum.map(fn {key, grouped_spans} -> signature_row(key, grouped_spans) end)
    |> Enum.sort_by(fn row ->
      {-row.count, to_string(row.entity), to_string(row.source_entity),
       to_string(row.likely_cause)}
    end)
    |> Enum.take(10)
  end

  defp signature_key(span, error_type) do
    metadata = Map.get(span, :metadata, %{}) || %{}

    %{
      entity: Map.get(span, :entity, :unknown),
      source_entity: Map.get(span, :source_entity, :unknown),
      recognizer: Map.get(span, :recognizer, Map.get(metadata, :recognizer, :unknown)),
      model_label: Map.get(metadata, :model_label, :none),
      template_id: Map.get(metadata, :template_id, :unknown),
      length_bucket: length_bucket(span),
      likely_cause: likely_cause(span, error_type)
    }
  end

  defp signature_row(key, spans) do
    metadata = Enum.map(spans, &(Map.get(&1, :metadata, %{}) || %{}))

    key
    |> Map.put(:count, length(spans))
    |> Map.put(
      :sample_ids,
      metadata
      |> Enum.map(&Map.get(&1, :sample_id))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.take(5)
    )
    |> Map.put(
      :template_ids,
      metadata
      |> Enum.map(&Map.get(&1, :template_id))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.take(5)
    )
  end

  def length_bucket(span) do
    start = Map.get(span, :byte_start, Map.get(span, :start, 0))
    finish = Map.get(span, :byte_end, Map.get(span, :end, start))
    span_length = max(finish - start, 0)

    cond do
      span_length <= 2 -> "0-2"
      span_length <= 5 -> "3-5"
      span_length <= 10 -> "6-10"
      span_length <= 20 -> "11-20"
      true -> "21+"
    end
  end

  def wrong_entity_matrix(pairs) do
    pairs
    |> Enum.map(fn {expected, predicted} ->
      {Map.get(expected, :entity, :unknown), Map.get(predicted, :entity, :unknown)}
    end)
    |> Enum.frequencies()
    |> Enum.reduce(%{}, fn {{expected_entity, predicted_entity}, count}, matrix ->
      Map.update(matrix, expected_entity, %{predicted_entity => count}, fn predictions ->
        Map.put(predictions, predicted_entity, count)
      end)
    end)
  end
end
