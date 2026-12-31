defmodule Obscura.Eval.PresidioCompatibility.PolicySelection do
  @moduledoc false

  @model_label_fp_labels ["GPE", "FAC", "LOC", "ORG", "PERSON"]

  def metric_summary(metrics, mode) do
    metrics
    |> Map.take([
      :strict,
      :redaction_coverage,
      :precision,
      :recall,
      :f1,
      :f2,
      :true_positives,
      :false_positives,
      :false_negatives,
      :offset_mismatches,
      :wrong_entity_type,
      :unsupported_expected_spans,
      :total_samples
    ])
    |> add_details(mode, metrics)
  end

  defp add_details(summary, :threshold, _metrics), do: summary

  defp add_details(summary, _mode, metrics) do
    summary
    |> Map.put(:span_iou, span_iou_summary(metrics))
    |> Map.put(:latency, latency_summary(metrics))
    |> Map.put(:location, entity_summary(metrics, :location))
    |> Map.put(:organization, entity_summary(metrics, :organization))
    |> Map.put(:cascade, Map.get(metrics, :cascade))
    |> Map.put(:model_label_false_positives, model_label_false_positive_counts(metrics))
  end

  defp entity_summary(metrics, entity) do
    entity_metrics =
      metrics
      |> Map.get(:per_entity, %{})
      |> Map.get(entity, %{})

    Map.take(entity_metrics, [
      :strict,
      :precision,
      :recall,
      :f1,
      :f2,
      :true_positives,
      :false_positives,
      :false_negatives,
      :offset_mismatches,
      :wrong_entity_type,
      :support_count,
      :prediction_count
    ])
  end

  defp span_iou_summary(metrics) do
    metrics
    |> Map.get(:span_iou, %{})
    |> Map.take([
      :precision,
      :recall,
      :f1,
      :f2,
      :true_positives,
      :false_positives,
      :false_negatives,
      :wrong_entity_type
    ])
  end

  defp latency_summary(metrics) do
    metrics
    |> Map.get(:latency, %{})
    |> Map.take([:mean_ms, :p95_ms])
  end

  defp model_label_false_positive_counts(metrics) do
    false_positives =
      metrics
      |> Map.get(:model_label_errors, %{})
      |> Map.get(:false_positives, %{})

    Map.new(@model_label_fp_labels, fn label ->
      {label, false_positives |> Map.get(label, %{}) |> Map.get(:count, 0)}
    end)
  end

  @doc false
  def policy_deltas([]), do: []

  def policy_deltas(rows) do
    baseline = Enum.find(rows, &(&1.policy_name == :v18_train_selected)) || hd(rows)

    Enum.map(rows, fn row ->
      Map.put(row, :delta_from_baseline, policy_delta(row, baseline))
    end)
  end

  defp policy_delta(row, baseline) do
    %{
      global: %{
        precision: delta(row, baseline, :precision),
        recall: delta(row, baseline, :recall),
        f1: delta(row, baseline, :f1),
        f2: delta(row, baseline, :f2),
        true_positives: delta(row, baseline, :true_positives),
        false_positives: delta(row, baseline, :false_positives),
        false_negatives: delta(row, baseline, :false_negatives)
      },
      location: entity_delta(row, baseline, :location),
      organization: entity_delta(row, baseline, :organization),
      model_label_false_positives:
        Map.new(@model_label_fp_labels, fn label ->
          {label,
           (get_in(row, [:model_label_false_positives, label]) || 0) -
             (get_in(baseline, [:model_label_false_positives, label]) || 0)}
        end)
    }
  end

  defp entity_delta(row, baseline, entity) do
    %{
      precision: nested_delta(row, baseline, entity, :precision),
      recall: nested_delta(row, baseline, entity, :recall),
      f1: nested_delta(row, baseline, entity, :f1),
      true_positives: nested_delta(row, baseline, entity, :true_positives),
      false_positives: nested_delta(row, baseline, entity, :false_positives),
      false_negatives: nested_delta(row, baseline, entity, :false_negatives)
    }
  end

  defp delta(row, baseline, key) do
    numeric(row, key) - numeric(baseline, key)
  end

  defp nested_delta(row, baseline, parent, key) do
    numeric(Map.get(row, parent, %{}), key) - numeric(Map.get(baseline, parent, %{}), key)
  end

  defp numeric(map, key), do: Map.get(map, key) || 0

  @doc false
  def select_policy_row(rows, opts \\ []) when is_list(rows) do
    objective = policy_selection_objective(opts)
    candidates = constrained_policy_rows(rows, objective, opts)

    Enum.max_by(candidates, &policy_selection_key(&1, objective))
  end

  defp constrained_policy_rows(rows, :global_f1_under_fp_cap, opts) do
    cap = Keyword.get(opts, :policy_fp_cap) || :infinity

    filtered =
      Enum.filter(rows, fn row ->
        cap == :infinity or numeric(row, :false_positives) <= cap
      end)

    if filtered == [], do: rows, else: filtered
  end

  defp constrained_policy_rows(rows, :open_class_recall_under_global_f1_floor, opts) do
    floor = Keyword.get(opts, :policy_global_f1_floor, 0.0)

    filtered =
      Enum.filter(rows, fn row ->
        (Map.get(row, :f1) || 0.0) >= floor
      end)

    if filtered == [], do: rows, else: filtered
  end

  defp constrained_policy_rows(rows, _objective, _opts), do: rows

  defp policy_selection_key(row, :location_organization_recall) do
    {
      open_class_average_metric(row, :recall),
      open_class_count_metric(row, :true_positives),
      -open_class_count_metric(row, :false_negatives),
      -(Map.get(row, :false_positives) || 0),
      Map.get(row, :f1) || 0.0
    }
  end

  defp policy_selection_key(row, :location_organization_f1) do
    {
      open_class_average_metric(row, :f1),
      open_class_average_metric(row, :recall),
      -(Map.get(row, :false_positives) || 0),
      Map.get(row, :f1) || 0.0
    }
  end

  defp policy_selection_key(row, :organization_f1) do
    organization = Map.get(row, :organization, %{})

    {
      numeric(organization, :f1),
      numeric(organization, :recall),
      -numeric(organization, :false_positives),
      Map.get(row, :f1) || 0.0
    }
  end

  defp policy_selection_key(row, :location_f1) do
    location = Map.get(row, :location, %{})

    {
      numeric(location, :f1),
      numeric(location, :recall),
      -numeric(location, :false_positives),
      Map.get(row, :f1) || 0.0
    }
  end

  defp policy_selection_key(row, :global_f1_under_fp_cap) do
    {
      Map.get(row, :f1) || 0.0,
      Map.get(row, :recall) || 0.0,
      -(Map.get(row, :false_positives) || 0)
    }
  end

  defp policy_selection_key(row, :open_class_recall_under_global_f1_floor) do
    {
      open_class_average_metric(row, :recall),
      open_class_count_metric(row, :true_positives),
      -open_class_count_metric(row, :false_negatives),
      Map.get(row, :f1) || 0.0,
      -(Map.get(row, :false_positives) || 0)
    }
  end

  defp policy_selection_key(row, _objective),
    do: policy_selection_key(row, :global_f1_under_fp_cap)

  defp open_class_average_metric(row, key) do
    location = get_in(row, [:location, key]) || 0.0
    organization = get_in(row, [:organization, key]) || 0.0

    (location + organization) / 2
  end

  defp open_class_count_metric(row, key) do
    (get_in(row, [:location, key]) || 0) + (get_in(row, [:organization, key]) || 0)
  end

  def policy_selection_objective(opts) do
    Keyword.get(opts, :policy_selection_objective, :global_f1_under_fp_cap)
  end

  def policy_selection_constraints(opts) do
    %{
      fp_cap: Keyword.get(opts, :policy_fp_cap),
      global_f1_floor: Keyword.get(opts, :policy_global_f1_floor)
    }
  end
end
