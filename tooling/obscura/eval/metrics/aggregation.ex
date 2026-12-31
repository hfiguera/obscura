defmodule Obscura.Eval.Metrics.Aggregation do
  @moduledoc false

  alias Obscura.Eval.Metrics.Coverage
  alias Obscura.Eval.Metrics.Overlap
  alias Obscura.Eval.Metrics.Statistics

  @empty_examples %{
    false_positives: [],
    false_negatives: [],
    offset_mismatches: [],
    wrong_entity_type: [],
    unsupported: []
  }

  # Reuse the exact same scored samples for the overall and per-template reports.
  def summarize(scored) do
    templates =
      scored
      |> Enum.group_by(& &1.template_id)
      |> Map.new(fn {template_id, rows} ->
        metrics =
          rows
          |> aggregate()
          |> Map.drop([:examples, :error_buckets, :error_signatures])
          |> Map.put(:sample_count, length(rows))

        {template_id, metrics}
      end)

    Map.put(aggregate(scored), :per_template, templates)
  end

  defp aggregate(rows) do
    scores = Enum.map(rows, & &1.metrics)
    latency = Enum.map(rows, & &1.latency_ms)
    stage_latency = for %{stage_latency_ms: stages} <- rows, not is_nil(stages), do: stages
    total_samples = length(rows)

    counts =
      Enum.reduce(scores, empty_counts(total_samples), fn score, acc ->
        %{
          acc
          | true_positives: acc.true_positives + score.true_positives,
            false_positives: acc.false_positives + score.false_positives,
            false_negatives: acc.false_negatives + score.false_negatives,
            offset_mismatches: acc.offset_mismatches + score.offset_mismatches,
            wrong_entity_type: acc.wrong_entity_type + score.wrong_entity_type,
            unsupported_expected_spans:
              acc.unsupported_expected_spans + score.unsupported_expected_spans,
            total_expected_spans: acc.total_expected_spans + score.total_expected_spans,
            total_supported_expected_spans:
              acc.total_supported_expected_spans + score.total_supported_expected_spans,
            total_predicted_spans: acc.total_predicted_spans + score.total_predicted_spans
        }
      end)

    counts
    |> Statistics.exact_metrics()
    |> Coverage.put_summary(rows)
    |> Map.put(:span_iou, aggregate_span_iou(scores))
    |> Map.put(:span_normalization, aggregate_span_normalization(scores))
    |> Map.put(:per_entity, aggregate_per_entity(scores))
    |> Map.put(:latency, Statistics.latency_summary(latency))
    |> Map.put(:stage_latency, stage_latency_summary(stage_latency))
    |> Map.put(:error_buckets, aggregate_error_buckets(scores))
    |> Map.put(:wrong_entity_matrix, aggregate_wrong_entity_matrix(scores))
    |> Map.put(:error_signatures, aggregate_error_signatures(scores))
    |> Map.put(:model_label_errors, aggregate_model_label_errors(scores))
    |> Map.put(:actionable_errors, aggregate_actionable_errors(scores))
    |> Map.put(:model_errors, aggregate_model_errors(scores))
    |> Map.put(:examples, aggregate_examples(scores))
  end

  defp stage_latency_summary([]), do: %{}

  defp stage_latency_summary(rows) do
    rows
    |> Enum.flat_map(&Map.keys/1)
    |> Enum.uniq()
    |> Enum.sort()
    |> Map.new(fn key ->
      values =
        rows
        |> Enum.map(&Map.get(&1, key))
        |> Enum.filter(&is_number/1)

      {key, Statistics.latency_summary(values)}
    end)
  end

  defp empty_counts(total_samples) do
    %{
      true_positives: 0,
      false_positives: 0,
      false_negatives: 0,
      offset_mismatches: 0,
      wrong_entity_type: 0,
      unsupported_expected_spans: 0,
      total_expected_spans: 0,
      total_supported_expected_spans: 0,
      total_predicted_spans: 0,
      total_samples: total_samples
    }
  end

  defp aggregate_per_entity(scores) do
    scores
    |> Enum.flat_map(&Map.to_list(&1.per_entity))
    |> Enum.group_by(fn {entity, _metrics} -> entity end, fn {_entity, metrics} -> metrics end)
    |> Map.new(fn {entity, metrics} ->
      counts =
        Enum.reduce(metrics, empty_entity_counts(), fn metric, acc ->
          %{
            acc
            | support_count: acc.support_count + metric.support_count,
              prediction_count: acc.prediction_count + metric.prediction_count,
              true_positives: acc.true_positives + metric.true_positives,
              false_positives: acc.false_positives + metric.false_positives,
              false_negatives: acc.false_negatives + metric.false_negatives,
              offset_mismatches: acc.offset_mismatches + metric.offset_mismatches,
              wrong_entity_type: acc.wrong_entity_type + metric.wrong_entity_type
          }
        end)

      {entity, Statistics.exact_metrics(counts)}
    end)
  end

  defp empty_entity_counts do
    %{
      support_count: 0,
      prediction_count: 0,
      true_positives: 0,
      false_positives: 0,
      false_negatives: 0,
      offset_mismatches: 0,
      wrong_entity_type: 0
    }
  end

  defp aggregate_examples(scores) do
    Map.new(@empty_examples, fn {key, _value} ->
      {key, scores |> Enum.flat_map(&Map.fetch!(&1.examples, key)) |> Enum.take(10)}
    end)
  end

  defp aggregate_error_buckets(scores) do
    scores
    |> Enum.map(&Map.fetch!(&1, :error_buckets))
    |> Enum.reduce(empty_error_buckets(), &merge_error_buckets/2)
  end

  defp aggregate_error_signatures(scores) do
    scores
    |> Enum.map(&Map.get(&1, :error_signatures, %{false_positives: [], false_negatives: []}))
    |> Enum.reduce(%{false_positives: [], false_negatives: []}, fn signatures, acc ->
      %{
        false_positives:
          merge_signature_rows(acc.false_positives, Map.get(signatures, :false_positives, [])),
        false_negatives:
          merge_signature_rows(acc.false_negatives, Map.get(signatures, :false_negatives, []))
      }
    end)
  end

  defp aggregate_model_label_errors(scores) do
    scores
    |> Enum.map(&Map.get(&1, :model_label_errors, empty_model_label_errors()))
    |> Enum.reduce(empty_model_label_errors(), &merge_model_label_errors/2)
  end

  defp aggregate_actionable_errors(scores) do
    scores
    |> Enum.map(&Map.get(&1, :actionable_errors, empty_actionable_errors()))
    |> Enum.reduce(empty_actionable_errors(), &merge_actionable_errors/2)
  end

  defp aggregate_model_errors(scores) do
    scores
    |> Enum.flat_map(&Map.get(&1, :model_errors, []))
    |> Enum.sort_by(fn row ->
      {to_string(Map.get(row, :error_type)), to_string(Map.get(row, :entity)),
       to_string(Map.get(row, :model_label)), Map.get(row, :sample_id) || 0}
    end)
    |> Enum.take(100)
  end

  defp empty_actionable_errors do
    %{
      top_false_positive_tokens_by_model_label: [],
      top_false_negative_tokens_by_expected_entity: [],
      location_false_positives_by_model_label: [],
      location_false_negatives_by_template_context: [],
      organization_false_negatives_by_template_context: [],
      offset_mismatch_rows: [],
      wrong_entity_type_rows: []
    }
  end

  defp merge_actionable_errors(right, left) do
    Map.new(empty_actionable_errors(), fn {key, _empty} ->
      {key, merge_actionable_rows(Map.get(left, key, []), Map.get(right, key, []))}
    end)
  end

  defp merge_actionable_rows(left, right) do
    (left ++ right)
    |> Enum.group_by(
      &Map.take(&1, [
        :label,
        :source_label,
        :entity,
        :token_shape,
        :score_bucket,
        :context_state,
        :boundary_state,
        :template_id
      ])
    )
    |> Enum.map(fn {_key, rows} ->
      merge_report_rows(rows)
    end)
    |> Enum.sort_by(fn row ->
      {-row.count, to_string(row.label), to_string(row.source_label), to_string(row.token_shape)}
    end)
    |> Enum.take(15)
  end

  defp empty_model_label_errors do
    %{
      false_positives: %{},
      false_negatives: %{},
      offset_mismatches: %{},
      wrong_entity_type: %{}
    }
  end

  defp merge_model_label_errors(right, left) do
    Map.new(empty_model_label_errors(), fn {error_type, _empty} ->
      {error_type,
       merge_error_groups(Map.get(left, error_type, %{}), Map.get(right, error_type, %{}))}
    end)
  end

  defp merge_error_groups(left, right) do
    (map_keys(left) ++ map_keys(right))
    |> Enum.uniq()
    |> Map.new(fn label ->
      {label, merge_error_group(Map.get(left, label), Map.get(right, label), label)}
    end)
  end

  defp merge_error_group(nil, group, _label), do: group
  defp merge_error_group(group, nil, _label), do: group

  defp merge_error_group(left, right, label) do
    %{
      label: label,
      count: Map.get(left, :count, 0) + Map.get(right, :count, 0),
      entities: merge_count_maps(Map.get(left, :entities, %{}), Map.get(right, :entities, %{})),
      templates:
        merge_count_maps(Map.get(left, :templates, %{}), Map.get(right, :templates, %{}))
        |> Enum.sort_by(fn {template_id, count} -> {-count, to_string(template_id)} end)
        |> Enum.take(5)
        |> Map.new(),
      examples: Enum.take(Map.get(left, :examples, []) ++ Map.get(right, :examples, []), 5)
    }
    |> maybe_merge_count_field(:entity, left, right)
    |> maybe_merge_count_field(:recognizer, left, right)
  end

  defp maybe_merge_count_field(group, key, left, right) do
    if Map.has_key?(left, key) or Map.has_key?(right, key) do
      Map.put(group, key, merge_count_maps(Map.get(left, key, %{}), Map.get(right, key, %{})))
    else
      group
    end
  end

  defp merge_count_maps(left, right) do
    Map.merge(left, right, fn _key, left_count, right_count -> left_count + right_count end)
  end

  defp merge_signature_rows(left, right) do
    (left ++ right)
    |> Enum.group_by(&signature_row_key/1)
    |> Enum.map(fn {_key, rows} -> merge_signature_group(rows) end)
    |> Enum.sort_by(fn row ->
      {-row.count, to_string(row.entity), to_string(row.source_entity),
       to_string(row.likely_cause)}
    end)
    |> Enum.take(10)
  end

  defp signature_row_key(row) do
    Map.take(row, [
      :entity,
      :source_entity,
      :recognizer,
      :model_label,
      :template_id,
      :length_bucket,
      :likely_cause
    ])
  end

  defp merge_signature_group(rows) do
    merge_report_rows(rows)
  end

  defp merge_report_rows(rows) do
    rows
    |> hd()
    |> Map.drop([:count, :sample_ids, :template_ids])
    |> Map.put(:count, Enum.reduce(rows, 0, &(&1.count + &2)))
    |> Map.put(
      :sample_ids,
      rows |> Enum.flat_map(&Map.get(&1, :sample_ids, [])) |> Enum.uniq() |> Enum.take(5)
    )
    |> Map.put(
      :template_ids,
      rows |> Enum.flat_map(&Map.get(&1, :template_ids, [])) |> Enum.uniq() |> Enum.take(5)
    )
  end

  defp aggregate_wrong_entity_matrix(scores) do
    Enum.reduce(scores, %{}, fn score, acc ->
      merge_wrong_entity_matrix(acc, Map.get(score, :wrong_entity_matrix, %{}))
    end)
  end

  defp merge_wrong_entity_matrix(left, right) do
    Enum.reduce(right, left, fn {expected_entity, predictions}, matrix ->
      Map.update(matrix, expected_entity, predictions, &merge_prediction_counts(&1, predictions))
    end)
  end

  defp merge_prediction_counts(existing, predictions) do
    Map.merge(existing, predictions, fn _predicted_entity, left_count, right_count ->
      left_count + right_count
    end)
  end

  defp empty_error_buckets do
    %{
      false_positives: %{},
      false_negatives: %{},
      offset_mismatches: %{},
      wrong_entity_type: %{},
      unsupported: %{}
    }
  end

  defp merge_error_buckets(right, left) do
    Map.new(empty_error_buckets(), fn {error_type, _empty} ->
      {error_type,
       merge_entity_buckets(Map.get(left, error_type, %{}), Map.get(right, error_type, %{}))}
    end)
  end

  defp merge_entity_buckets(left, right) do
    (map_keys(left) ++ map_keys(right))
    |> Enum.uniq()
    |> Map.new(fn entity ->
      left_bucket = Map.get(left, entity, %{count: 0, examples: []})
      right_bucket = Map.get(right, entity, %{count: 0, examples: []})

      {entity,
       %{
         count: left_bucket.count + right_bucket.count,
         likely_causes:
           merge_likely_causes(
             Map.get(left_bucket, :likely_causes, %{}),
             Map.get(right_bucket, :likely_causes, %{})
           ),
         examples: Enum.take(left_bucket.examples ++ right_bucket.examples, 5)
       }}
    end)
  end

  defp map_keys(map), do: Enum.map(map, fn {key, _value} -> key end)

  defp merge_likely_causes(left, right) do
    Map.merge(left, right, fn _cause, left_count, right_count -> left_count + right_count end)
  end

  defp aggregate_span_iou([]), do: Overlap.score_iou([], [], [])

  defp aggregate_span_iou(scores) do
    counts = aggregate_iou_counts(scores)

    counts
    |> Map.merge(Statistics.ratios(counts))
    |> Map.put(
      :iou_threshold,
      scores |> hd() |> Map.fetch!(:span_iou) |> Map.fetch!(:iou_threshold)
    )
  end

  defp aggregate_span_normalization([]) do
    %{
      mode: :unavailable,
      expected_merge_count: 0,
      predicted_merge_count: 0,
      span_iou: Overlap.score_iou([], [], [])
    }
  end

  defp aggregate_span_normalization(scores) do
    normalized_scores = Enum.map(scores, &Map.fetch!(&1, :span_normalization))

    counts = aggregate_iou_counts(normalized_scores)

    %{
      mode: :skip_word_adjacent,
      expected_merge_count:
        Enum.reduce(normalized_scores, 0, &(&2 + Map.get(&1, :expected_merge_count, 0))),
      predicted_merge_count:
        Enum.reduce(normalized_scores, 0, &(&2 + Map.get(&1, :predicted_merge_count, 0))),
      span_iou:
        counts
        |> Map.merge(Statistics.ratios(counts))
        |> Map.put(
          :iou_threshold,
          normalized_scores |> hd() |> Map.fetch!(:span_iou) |> Map.fetch!(:iou_threshold)
        )
    }
  end

  defp aggregate_iou_counts(scores) do
    Enum.reduce(scores, empty_iou_counts(), fn score, acc ->
      iou_score = Map.fetch!(score, :span_iou)

      %{
        acc
        | true_positives: acc.true_positives + iou_score.true_positives,
          false_positives: acc.false_positives + iou_score.false_positives,
          false_negatives: acc.false_negatives + iou_score.false_negatives,
          wrong_entity_type: acc.wrong_entity_type + iou_score.wrong_entity_type,
          total_supported_expected_spans:
            acc.total_supported_expected_spans + iou_score.total_supported_expected_spans,
          total_predicted_spans: acc.total_predicted_spans + iou_score.total_predicted_spans,
          examples: merge_iou_examples(acc.examples, iou_score.examples)
      }
    end)
  end

  defp empty_iou_counts do
    %{
      true_positives: 0,
      false_positives: 0,
      false_negatives: 0,
      wrong_entity_type: 0,
      total_supported_expected_spans: 0,
      total_predicted_spans: 0,
      examples: %{false_positives: [], false_negatives: [], wrong_entity_type: []}
    }
  end

  defp merge_iou_examples(left, right) do
    %{
      false_positives: Enum.take(left.false_positives ++ right.false_positives, 10),
      false_negatives: Enum.take(left.false_negatives ++ right.false_negatives, 10),
      wrong_entity_type: Enum.take(left.wrong_entity_type ++ right.wrong_entity_type, 10)
    }
  end
end
