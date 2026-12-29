defmodule Obscura.Eval.DetectionErrorAnalysis do
  @moduledoc """
  Cross-tabulates one-to-one detection outcomes with default replacement coverage.

  Each gold span contributes one outcome and one coverage state. Diagnostics
  are independent observations and may overlap. Only fixed labels and counts
  leave the scorer, even for unknown input entities.
  """

  alias Obscura.Conflict
  alias Obscura.Eval.{EntityMapping, Metrics, RedactionCoverage}
  alias Obscura.Profile.Runtime
  alias Obscura.Validator.{IBAN, Luhn}

  @entities [:unknown | Enum.uniq(Enum.map(EntityMapping.rows(), & &1.obscura_entity))]
  @model_entities [:location, :organization, :person]

  @doc "Evaluates validated samples with a prepared stable profile."
  def run(samples, %Runtime{} = runtime) do
    supported = Keyword.fetch!(runtime.analyzer_options, :entities)
    probe = threshold_probe(runtime)

    Enum.reduce_while(samples, {:ok, %{}}, fn sample, {:ok, acc} ->
      case observe(sample, runtime, probe) do
        {:ok, observations} ->
          {:cont, {:ok, merge(acc, score(sample, supported, observations))}}

        {:error, _} ->
          {:halt, {:error, :observation_failed}}
      end
    end)
  end

  # Default redaction preserves the pre-conflict spans. Reuse that inference
  # for detection so the two views see identical model output.
  defp observe(%{text: text, spans: gold}, runtime, probe) do
    with {:ok, candidates} <- candidates(text, runtime),
         {:ok, %{status: :ran, items: items}} <-
           Obscura.anonymize(text, candidates, telemetry: false),
         {:ok, relaxed} <- probe_missing(text, gold, candidates, probe) do
      {:ok, %{candidates: candidates, items: items, relaxed: relaxed}}
    else
      _ -> {:error, :observation_failed}
    end
  end

  defp candidates(text, runtime) do
    Obscura.analyze(text,
      profile: runtime,
      conflict_strategy: :none,
      include_text: false,
      telemetry: false
    )
  end

  # Change only the primary NER score floors. Keep the actual serving,
  # context requirements, label mapping and Accurate's secondary gate.
  defp threshold_probe(%{profile: profile} = runtime) when profile in [:balanced, :accurate] do
    update_in(runtime.resources.primary.model_spec.policy, fn policy ->
      Keyword.merge(policy,
        score_threshold: 0.0,
        per_entity_thresholds: %{},
        per_label_thresholds: %{}
      )
    end)
  end

  defp threshold_probe(_runtime), do: nil

  defp probe_missing(_text, _gold, _candidates, nil), do: {:ok, []}

  defp probe_missing(text, gold, candidates, probe) do
    if Enum.any?(gold, &(&1.entity in @model_entities and not exact?(&1, candidates))) do
      candidates(text, probe)
    else
      {:ok, []}
    end
  end

  @doc false
  def score(
        %{spans: gold, text: text},
        supported,
        %{candidates: candidates, items: items} = observations
      ) do
    predictions = Conflict.resolve(candidates, :default)
    coverage = RedactionCoverage.byte_coverage(gold, items)

    {expected, unsupported} =
      coverage.spans
      |> Enum.with_index(fn {span, state, gap}, index ->
        %{
          entity: span.entity,
          byte_start: span.byte_start,
          byte_end: span.byte_end,
          state: state,
          gap: gap,
          source: Map.get(span, :source_entity),
          index: index
        }
      end)
      |> Enum.split_with(&(&1.entity in supported))

    {exact, offsets, wrong, missing, extra} = Metrics.match_spans(expected, predictions)

    outcomes =
      Enum.map(exact, fn {span, _} -> {span, :exact} end) ++
        Enum.map(offsets, fn {span, _} -> {span, :offset_mismatch} end) ++
        Enum.map(wrong, fn {span, _} -> {span, :wrong_entity} end) ++
        Enum.map(missing, &{&1, :missed}) ++ Enum.map(unsupported, &{&1, :unsupported})

    base =
      coverage
      |> Map.delete(:spans)
      |> Map.merge(%{
        documents: 1,
        documents_with_uncovered_pii: if(coverage.uncovered_bytes > 0, do: 1, else: 0),
        annotations: length(gold),
        predictions: length(predictions),
        unmatched_predictions: length(extra),
        per_entity: %{}
      })

    context = Map.merge(observations, %{gold: expected ++ unsupported, predictions: predictions})

    report =
      Enum.reduce(outcomes, base, fn {span, outcome}, acc ->
        value = binary_part(text, span.byte_start, span.byte_end - span.byte_start)
        evidence = evidence(span, outcome, value, context)

        acc
        |> count([:outcomes, outcome, span.state])
        |> count([:per_entity, label(span), :outcomes, outcome, span.state])
        |> add_evidence(span, evidence)
        |> add_gap(span, value)
      end)

    report
    |> count_predictions(predictions, extra, gold)
    |> count_confusions(wrong)
  end

  defp count_predictions(report, predictions, extra, gold) do
    report = Enum.reduce(predictions, report, &count(&2, [:per_entity, label(&1), :predictions]))

    Enum.reduce(extra, report, fn prediction, acc ->
      bucket =
        if Enum.any?(gold, &(Metrics.iou(&1, prediction) > 0)),
          do: :overlapping,
          else: :unannotated

      count(acc, [:per_entity, label(prediction), :unmatched, bucket])
    end)
  end

  defp count_confusions(report, wrong) do
    Enum.reduce(wrong, report, fn {span, prediction}, acc ->
      count(acc, [:per_entity, label(span), :predicted_as, label(prediction)])
    end)
  end

  defp evidence(span, outcome, value, observations) do
    %{
      repeated_range:
        Enum.any?(observations.gold, &(&1.index != span.index and same_range?(span, &1))),
      mapped_cvv: span.entity == :credit_card and span.source == "cvv",
      mapped_swift_bic: span.entity == :iban and span.source == "swift_bic",
      mapped_time: span.entity == :date_time and span.source == "time",
      edge_whitespace: String.trim(value) != value,
      conflict_filtered:
        exact?(span, observations.candidates) and
          not exact?(span, observations.predictions),
      threshold_sensitive:
        span.entity in @model_entities and
          not exact?(span, observations.candidates) and exact?(span, observations.relaxed),
      validator_rejected: outcome not in [:unsupported, :exact] and rejected?(span.entity, value)
    }
    |> Enum.filter(fn {_, present} -> present end)
    |> Enum.map(&elem(&1, 0))
  end

  defp add_evidence(report, span, evidence) do
    Enum.reduce(
      evidence,
      report,
      &count(&2, [:per_entity, label(span), :evidence, &1, span.state])
    )
  end

  defp rejected?(:credit_card, value) do
    Regex.match?(~r/\A(?:[0-9][ -]?){13,19}\z/, value) and
      not Luhn.valid?(String.replace(value, [" ", "-"], ""))
  end

  defp rejected?(:iban, value) do
    Regex.match?(~r/\A(?:DE|GB|FR|NL)[0-9A-Za-z ]{12,34}\z/i, value) and not IBAN.valid?(value)
  end

  defp rejected?(_, _), do: false

  defp add_gap(report, %{gap: 0}, _value), do: report

  defp add_gap(report, span, value) do
    path = [:per_entity, label(span)]
    report = count(report, path ++ [:uncovered_span_bytes], span.gap)

    case shape(span.entity, value) do
      nil -> report
      shape -> count(report, path ++ [:gap_shapes, shape, span.state])
    end
  end

  defp shape(:phone, value) do
    cond do
      Regex.match?(~r/(?:ext\.?|extension|x)\s*\d+\z/i, value) -> :extension
      String.starts_with?(value, ["+", "00"]) -> :international_prefix
      byte_size(String.replace(value, ~r/\D/, "")) < 10 -> :short
      true -> :other
    end
  end

  defp shape(:date_time, value) do
    cond do
      Regex.match?(~r/\A[0-9]{4}\z/, value) -> :four_digits
      Regex.match?(~r/\d:\d/, value) -> :clock
      Regex.match?(~r/\d[-.\/]\d/, value) -> :numeric_separator
      Regex.match?(~r/\p{L}/u, value) -> :contains_letters
      true -> :other
    end
  end

  defp shape(:street_address, value) do
    cond do
      Regex.match?(~r/\A[0-9]+\z/, value) -> :digits_only
      Regex.match?(~r/\A[0-9]+\s+\p{L}/u, value) -> :number_then_word
      Regex.match?(~r/\A(?:apt|suite|unit|floor|room)\b/i, value) -> :unit_prefix
      Regex.match?(~r/\A(?:p\.?\s*o\.?\s*box|psc|uss|usns)\b/i, value) -> :postal_or_military
      Regex.match?(~r/\A[^0-9].*[0-9]\z/s, value) -> :number_last
      not Regex.match?(~r/[0-9]/, value) -> :no_digits
      String.contains?(value, ["\n", ","]) -> :comma_or_newline
      true -> :other
    end
  end

  defp shape(:credit_card, value) do
    cond do
      Regex.match?(~r/\A[0-9]{3,4}\z/, value) -> :short_code
      rejected?(:credit_card, value) -> :invalid_luhn
      true -> :other
    end
  end

  defp shape(_, _), do: nil

  defp same_range?(a, b), do: a.byte_start == b.byte_start and a.byte_end == b.byte_end

  defp exact?(span, spans),
    do: Enum.any?(spans, &(&1.entity == span.entity and same_range?(span, &1)))

  defp label(%{entity: entity}) when entity in @entities, do: entity
  defp label(_), do: :other

  defp count(report, keys, amount \\ 1) do
    path = Enum.map(Enum.drop(keys, -1), &Access.key(&1, %{}))
    update_in(report, path ++ [Access.key(List.last(keys), 0)], &(&1 + amount))
  end

  defp merge(a, b) when is_map(a), do: Map.merge(a, b, fn _, x, y -> merge(x, y) end)
  defp merge(a, b), do: a + b
end
