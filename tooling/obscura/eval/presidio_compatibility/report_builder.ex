defmodule Obscura.Eval.PresidioCompatibility.ReportBuilder do
  @moduledoc false

  alias Obscura.Eval.Metrics
  alias Obscura.Eval.PresidioCompatibility.ModelMetadata
  alias Obscura.Eval.PresidioCompatibility.ProfileDescriptions
  alias Obscura.Eval.PresidioCompatibility.Profiles
  alias Obscura.Eval.Report
  alias Obscura.Profile, as: ProductProfile

  def build(dataset, samples, metrics, profile, opts) do
    scope = scope(opts)

    report =
      Report.build(
        run_id: run_id(dataset.name, profile, scope, opts),
        phase: "presidio_compatibility",
        adapter: ProfileDescriptions.adapter_name(profile),
        profile: profile,
        dataset: %{
          name: dataset.name,
          source: dataset.source,
          version: dataset.version,
          sample_count: length(samples),
          sample_ids: Enum.map(samples, & &1.id),
          full_sample_count: dataset.sample_count,
          original_sample_count: Map.get(dataset, :original_sample_count, dataset.sample_count),
          invalid_sample_count: Map.get(dataset, :invalid_sample_count, 0),
          entity_counts: Map.get(dataset, :entity_counts, %{}),
          supported_entity_counts: Map.get(dataset, :supported_entity_counts, %{}),
          unsupported_entity_counts: Map.get(dataset, :unsupported_entity_counts, %{}),
          requested_entities: Profiles.requested_entities(profile, opts),
          template_split: Map.get(dataset, :template_split),
          template_summary: template_summary(samples),
          smoke: not Keyword.get(opts, :full, false),
          scope: Atom.to_string(scope)
        },
        offset_mode: %{
          input: "character",
          internal: "byte",
          scoring: "byte",
          conversion: "validated"
        },
        metrics: metrics,
        threshold_sweep: Keyword.get(opts, :threshold_sweep_data),
        limitations: ProfileDescriptions.limitations(profile, scope)
      )

    report
    |> put_profile_identity(profile, opts)
    |> ModelMetadata.maybe_put_model(profile, opts)
    |> ModelMetadata.maybe_put_secondary_gate(samples, profile)
  end

  defp put_profile_identity(report, profile, opts) do
    report
    |> Map.put(
      :requested_profile,
      opts |> Keyword.get(:requested_profile, profile) |> to_string()
    )
    |> Map.put(:resolved_profile, to_string(profile))
  end

  defp template_summary(samples) do
    template_ids =
      samples
      |> Enum.map(&Map.get(&1, :template_id))
      |> Enum.reject(&is_nil/1)

    %{
      template_count: template_ids |> MapSet.new() |> MapSet.size(),
      sample_count_by_template:
        template_ids
        |> Enum.frequencies()
        |> Enum.sort_by(fn {template_id, _count} -> template_id end)
        |> Enum.take(25)
        |> Map.new()
    }
  end

  def skipped_report(profile, dataset, reason, opts) do
    dataset_name = dataset |> to_string() |> String.replace("-", "_")

    report =
      Report.build(
        run_id: run_id(dataset_name, profile, :skipped, opts),
        phase: "presidio_compatibility",
        adapter: ProfileDescriptions.adapter_name(profile),
        profile: profile,
        dataset: %{
          name: dataset_name,
          source: "eval/datasets/presidio_research",
          version: "presidio-research-snapshot",
          sample_count: 0,
          smoke: true,
          scope: "skipped",
          status: "skipped"
        },
        offset_mode: %{
          input: "character",
          internal: "byte",
          scoring: "byte",
          conversion: "not_run"
        },
        metrics: Metrics.score([], [], profile, total_samples: 0, latency_ms: []),
        skip_reason: skip_reason(profile, reason),
        limitations: [
          "Compatibility profile #{profile} was skipped: #{reason}",
          "No source text, detected values, model assets, credentials, or provider payloads were written."
        ]
      )

    report
    |> put_profile_identity(profile, opts)
    |> ModelMetadata.maybe_put_model(profile, opts)
  end

  def write_missing_dataset_report(opts, path, _reason) do
    profile = Keyword.get(opts, :profile, ProductProfile.default())
    dataset = Profiles.dataset_for(opts)

    report =
      Report.build(
        run_id: run_id(to_string(dataset), profile, :missing),
        phase: "presidio_compatibility",
        adapter: ProfileDescriptions.adapter_name(profile),
        profile: profile,
        dataset: %{
          name: to_string(dataset),
          source: path,
          version: "presidio-research-snapshot",
          sample_count: 0,
          smoke: true,
          scope: "missing",
          status: "missing"
        },
        offset_mode: %{
          input: "character",
          internal: "byte",
          scoring: "byte",
          conversion: "not_run"
        },
        metrics: Metrics.score([], [], profile, total_samples: 0, latency_ms: []),
        limitations: [
          "Presidio-Research dataset was not available for compatibility scoring.",
          "Restore the committed benchmark snapshots or choose another dataset alias."
        ]
      )

    Report.write_pair(
      report,
      "eval/reports/#{report.run_id}.json",
      "eval/reports/#{report.run_id}.md"
    )
  end

  defp skip_reason(profile, reason) do
    message = to_string(reason)

    %{
      profile: Atom.to_string(profile),
      category: skip_reason_category(message),
      message: message
    }
  end

  defp skip_reason_category(message) do
    cond do
      String.contains?(message, "opt-in missing") -> "opt_in_missing"
      String.contains?(message, "incomplete_safetensors_file") -> "checkpoint_incomplete"
      String.contains?(message, "checkpoint missing") -> "checkpoint_missing"
      String.contains?(message, "compatibility run failed") -> "run_failed"
      String.contains?(message, "not automatic") -> "manual_provider_required"
      String.contains?(message, "currently defined") -> "unsupported_profile"
      true -> "skipped"
    end
  end

  def safe_compatibility_failure(profile, reason) do
    code =
      cond do
        reason_has_code?(reason, :incomplete_safetensors_file) ->
          :incomplete_safetensors_file

        reason_has_code?(reason, :checkpoint_dir_not_found) ->
          :checkpoint_dir_not_found

        true ->
          :run_failed
      end

    "#{Profiles.profile_group_label(profile)} compatibility run failed (#{code})."
  end

  defp reason_has_code?(code, code), do: true

  defp reason_has_code?(reason, code) when is_tuple(reason) do
    reason
    |> Tuple.to_list()
    |> Enum.any?(&reason_has_code?(&1, code))
  end

  defp reason_has_code?(reason, code) when is_list(reason) do
    Enum.any?(reason, &reason_has_code?(&1, code))
  end

  defp reason_has_code?(_reason, _code), do: false

  defp scope(opts) do
    base_scope = if Keyword.get(opts, :full, false), do: :full, else: :smoke

    case Keyword.get(opts, :template_split, :all) do
      :all -> base_scope
      split -> :"#{split}_#{base_scope}"
    end
  end

  defp run_id(dataset, profile, scope, opts \\ []) do
    base = "presidio_compatibility_#{dataset}_#{profile}_#{scope}"

    case Keyword.get(opts, :run_suffix) do
      nil -> base
      "" -> base
      suffix -> "#{base}_#{safe_suffix(suffix)}"
    end
  end

  defp safe_suffix(suffix) do
    suffix
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_]+/, "_")
    |> String.trim("_")
  end
end
