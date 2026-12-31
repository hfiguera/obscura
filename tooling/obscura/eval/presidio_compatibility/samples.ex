defmodule Obscura.Eval.PresidioCompatibility.Samples do
  @moduledoc false

  alias Obscura.Eval.Metrics
  alias Obscura.Eval.PresidioCompatibility.AnalyzerOptions
  alias Obscura.Eval.PresidioCompatibility.Profiles
  alias Obscura.Eval.PresidioResearchLoader
  alias Obscura.Fixtures.ObscuraAnalyzerAdapter

  require Profiles

  @default_limit 25

  def load(dataset, profile, opts) do
    with {:ok, loaded} <-
           PresidioResearchLoader.load(
             dataset: dataset,
             profile: profile,
             invalid_span: :drop_sample,
             template_split: Keyword.get(opts, :template_split, :all),
             template_train_ratio: Keyword.get(opts, :template_train_ratio, 0.7)
           ) do
      {:ok, loaded, select(loaded.samples, profile, opts)}
    end
  end

  defp select(all_samples, profile, opts) do
    case Keyword.get(opts, :sample_ids) do
      sample_ids when is_list(sample_ids) ->
        filter_sample_ids(all_samples, sample_ids)

      _none ->
        if Keyword.get(opts, :full, false) do
          all_samples
        else
          limit = Keyword.get(opts, :limit, @default_limit)
          PresidioResearchLoader.smoke_subset(all_samples, profile, limit)
        end
    end
  end

  defp filter_sample_ids(samples, sample_ids) do
    wanted = MapSet.new(sample_ids)

    Enum.filter(samples, fn sample ->
      sample.id in wanted or to_string(sample.id) in wanted
    end)
  end

  defp metrics_opts(profile, opts) do
    case Keyword.get(opts, :entities) do
      nil -> []
      _entities -> [supported_entities: Profiles.requested_entities(profile, opts)]
    end
  end

  def score(results, profile, opts) do
    results
    |> Metrics.score_results(profile, metrics_opts(profile, opts))
    |> maybe_put_cascade_metrics(results, profile)
  end

  defp maybe_put_cascade_metrics(metrics, results, :hybrid_ner_tner_jean_location_cascade) do
    events = results |> Enum.map(&Map.get(&1, :cascade_event)) |> Enum.reject(&is_nil/1)
    total = length(events)
    run_count = Enum.count(events, & &1.secondary_run)

    summary = %{
      total_samples: total,
      secondary_run_count: run_count,
      secondary_skip_count: total - run_count,
      secondary_run_rate: ratio(run_count, total),
      secondary_skip_rate: ratio(total - run_count, total),
      secondary_proposed_count: Enum.reduce(events, 0, &(&1.secondary_proposed_count + &2)),
      secondary_accepted_count: Enum.reduce(events, 0, &(&1.secondary_accepted_count + &2)),
      trigger_reasons: events |> Enum.map(& &1.trigger_reason) |> Enum.frequencies()
    }

    Map.put(metrics, :cascade, summary)
  end

  defp maybe_put_cascade_metrics(metrics, _results, _profile), do: metrics

  defp ratio(_count, 0), do: 0.0
  defp ratio(count, total), do: count / total

  def run(samples, profile, serving, opts) do
    samples
    |> Enum.reduce_while({:ok, []}, fn sample, {:ok, acc} ->
      start = System.monotonic_time()
      {run_opts, timing_ref} = privacy_filter_timing_opts(profile, opts)
      {run_opts, cascade_ref} = cascade_observer_opts(profile, run_opts)

      case ObscuraAnalyzerAdapter.analyze(
             sample.text,
             AnalyzerOptions.build(sample, profile, serving, run_opts)
           ) do
        {:ok, predictions} ->
          result = %{
            sample: sample,
            expected: Enum.map(sample.spans, &tag_span(&1, sample, :expected)),
            predicted: Enum.map(predictions, &tag_span(&1, sample, :predicted)),
            latency_ms: elapsed_ms(start),
            stage_latency_ms: receive_privacy_filter_timings(timing_ref),
            cascade_event: receive_cascade_event(cascade_ref)
          }

          {:cont, {:ok, [result | acc]}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, results} -> {:ok, Enum.reverse(results)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp privacy_filter_timing_opts(profile, opts) when Profiles.is_privacy_filter(profile) do
    ref = make_ref()

    {
      opts
      |> Keyword.put(:privacy_filter_timing_ref, ref)
      |> Keyword.put(:privacy_filter_timing_recipient, self()),
      ref
    }
  end

  defp privacy_filter_timing_opts(_profile, opts), do: {opts, nil}

  defp cascade_observer_opts(:hybrid_ner_tner_jean_location_cascade, opts) do
    ref = make_ref()
    {Keyword.put(opts, :cascade_observer, {self(), ref}), ref}
  end

  defp cascade_observer_opts(_profile, opts), do: {opts, nil}

  defp receive_privacy_filter_timings(nil), do: nil

  defp receive_privacy_filter_timings(ref) do
    receive do
      {:privacy_filter_serving_timings, ^ref, timings} -> timings
    after
      0 -> nil
    end
  end

  defp receive_cascade_event(nil), do: nil

  defp receive_cascade_event(ref) do
    receive do
      {:ner_output_aware_cascade, ^ref, event} -> event
    after
      1_000 -> nil
    end
  end

  defp tag_span(span, sample, kind) do
    metadata =
      span
      |> Map.get(:metadata, %{})
      |> Kernel.||(%{})
      |> Map.merge(%{
        sample_id: sample.id,
        template_id: sample.template_id,
        source: sample.source,
        benchmark_kind: kind
      })

    Map.put(span, :metadata, metadata)
  end

  @doc false
  @spec output_fingerprint([map()]) :: String.t()
  def output_fingerprint(results) do
    results
    |> Enum.flat_map(fn result ->
      Enum.map(result.predicted, fn prediction ->
        metadata = Map.get(prediction, :metadata) || %{}

        {
          result.sample.id,
          prediction.entity,
          prediction.byte_start,
          prediction.byte_end,
          prediction.score,
          Map.get(metadata, :model_label),
          Map.get(metadata, :recognizer)
        }
      end)
    end)
    |> Enum.sort()
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp elapsed_ms(start) do
    System.monotonic_time()
    |> Kernel.-(start)
    |> System.convert_time_unit(:native, :microsecond)
    |> Kernel./(1000)
  end
end
