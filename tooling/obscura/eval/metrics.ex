defmodule Obscura.Eval.Metrics do
  @moduledoc """
  Exact-span metrics for Phase 0 fixture and benchmark reports.
  """

  alias Obscura.Eval.Metrics.Aggregation
  alias Obscura.Eval.Metrics.ErrorAnalysis
  alias Obscura.Eval.Metrics.ErrorDetails
  alias Obscura.Eval.Metrics.Overlap
  alias Obscura.Eval.Metrics.SpanMatching
  alias Obscura.Eval.Metrics.Statistics
  alias Obscura.Eval.Profile

  @doc """
  Scores expected spans against predicted spans for a profile.

  The top-level ratios retain compatibility scoring. The `:strict` map
  requires one-to-one matches on entity and both byte offsets, counting
  every prediction and every supported expected span.
  """
  @spec score([map()], [map()], atom(), keyword()) :: map()
  def score(expected, predicted, profile, opts \\ [])
      when is_list(expected) and is_list(predicted) and is_atom(profile) do
    latency_ms = Keyword.get(opts, :latency_ms, [])
    split = split_spans(expected, profile, Keyword.get(opts, :supported_entities))
    supported_expected = split.supported
    unsupported_expected = split.unsupported

    {true_positives, offset_mismatches, wrong_entity_type, false_negatives, false_positives} =
      SpanMatching.match_spans(supported_expected, predicted)

    per_entity = SpanMatching.per_entity_metrics(supported_expected, predicted)

    counts = %{
      true_positives: length(true_positives),
      false_positives: length(false_positives),
      false_negatives: length(false_negatives),
      offset_mismatches: length(offset_mismatches),
      wrong_entity_type: length(wrong_entity_type),
      unsupported_expected_spans: length(unsupported_expected),
      total_expected_spans: length(expected),
      total_supported_expected_spans: length(supported_expected),
      total_predicted_spans: length(predicted),
      total_samples: Keyword.get(opts, :total_samples, 1)
    }

    counts
    |> Statistics.exact_metrics()
    |> Map.put(:span_iou, Overlap.score_iou(supported_expected, predicted, opts))
    |> Map.put(
      :span_normalization,
      Overlap.span_normalization(supported_expected, predicted, opts)
    )
    |> Map.put(:per_entity, per_entity)
    |> Map.put(:latency, Statistics.latency_summary(latency_ms))
    |> Map.put(
      :error_buckets,
      ErrorAnalysis.error_buckets(
        false_positives,
        false_negatives,
        offset_mismatches,
        wrong_entity_type,
        unsupported_expected
      )
    )
    |> Map.put(:wrong_entity_matrix, ErrorAnalysis.wrong_entity_matrix(wrong_entity_type))
    |> Map.put(
      :error_signatures,
      ErrorAnalysis.error_signatures(false_positives, false_negatives)
    )
    |> Map.put(
      :model_label_errors,
      ErrorAnalysis.model_label_errors(
        false_positives,
        false_negatives,
        offset_mismatches,
        wrong_entity_type
      )
    )
    |> Map.put(
      :actionable_errors,
      ErrorDetails.actionable_errors(
        false_positives,
        false_negatives,
        offset_mismatches,
        wrong_entity_type
      )
    )
    |> Map.put(
      :model_errors,
      ErrorDetails.model_errors(
        false_positives,
        false_negatives,
        offset_mismatches,
        wrong_entity_type
      )
    )
    |> Map.put(
      :examples,
      examples(
        false_positives,
        false_negatives,
        offset_mismatches,
        wrong_entity_type,
        unsupported_expected
      )
    )
  end

  @doc """
  Scores runner result maps that include `:expected`, `:predicted`, and `:latency_ms`.

  Overall, per-entity and per-template scores use pooled counts.
  """
  @spec score_results([map()], atom(), keyword()) :: map()
  def score_results(results, profile, opts \\ []) when is_list(results) and is_atom(profile) do
    scored =
      Enum.map(results, fn result ->
        sample = Map.get(result, :sample, %{})
        score_opts = Keyword.put(opts, :sample_text, Map.get(sample, :text))
        metrics = score(result.expected, result.predicted, profile, score_opts)

        %{
          template_id: Map.get(sample, :template_id, :unknown),
          redaction_coverage: Map.get(result, :redaction_coverage),
          latency_ms: result.latency_ms,
          stage_latency_ms: Map.get(result, :stage_latency_ms),
          metrics: metrics
        }
      end)

    Aggregation.summarize(scored)
  end

  defp split_spans(expected, profile, nil), do: Profile.split_spans(expected, profile)

  defp split_spans(expected, _profile, supported_entities) when is_list(supported_entities) do
    supported_entities = MapSet.new(supported_entities)

    Enum.reduce(expected, %{supported: [], unsupported: []}, fn span, acc ->
      if span |> Map.fetch!(:entity) |> then(&MapSet.member?(supported_entities, &1)) do
        %{acc | supported: [span | acc.supported]}
      else
        %{acc | unsupported: [span | acc.unsupported]}
      end
    end)
    |> then(fn acc ->
      %{supported: Enum.reverse(acc.supported), unsupported: Enum.reverse(acc.unsupported)}
    end)
  end

  defp examples(
         false_positives,
         false_negatives,
         offset_mismatches,
         wrong_entity_type,
         unsupported
       ) do
    %{
      false_positives: Enum.take(false_positives, 10),
      false_negatives: Enum.take(false_negatives, 10),
      offset_mismatches: Enum.take(offset_mismatches, 10),
      wrong_entity_type: Enum.take(wrong_entity_type, 10),
      unsupported: Enum.take(unsupported, 10)
    }
  end

  @doc """
  Returns compatibility precision, recall, F1, and F2 for count maps.
  """
  @spec ratios(map()) :: map()
  defdelegate ratios(counts), to: Statistics

  @doc """
  Calculates byte-based intersection-over-union for two spans.
  """
  @spec iou(map(), map()) :: float()
  defdelegate iou(expected, predicted), to: SpanMatching

  @doc false
  defdelegate match_spans(expected, predicted), to: SpanMatching
end
