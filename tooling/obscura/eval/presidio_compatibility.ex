defmodule Obscura.Eval.PresidioCompatibility do
  @moduledoc """
  Presidio and Presidio-Research compatibility benchmark runner.

  This runner evaluates Obscura against converted Presidio-Research gold
  datasets without importing Python modules or mutating the inspiration
  repositories.
  """

  alias Obscura.Eval.PresidioCompatibility.Candidates
  alias Obscura.Eval.PresidioCompatibility.GLiNEROptions
  alias Obscura.Eval.PresidioCompatibility.PolicySelection
  alias Obscura.Eval.PresidioCompatibility.Profiles
  alias Obscura.Eval.PresidioCompatibility.ReportBuilder
  alias Obscura.Eval.PresidioCompatibility.Samples
  alias Obscura.Eval.PresidioCompatibility.ServingBuilder
  alias Obscura.Eval.PresidioCompatibility.Sweeps
  alias Obscura.Eval.Report
  alias Obscura.Profile, as: ProductProfile

  require Profiles

  @doc """
  Runs one compatibility benchmark report.
  """
  @spec run(keyword()) :: {:ok, map()} | {:error, term()}
  def run(opts \\ []) do
    with {:ok, opts} <- Profiles.normalize(opts) do
      profile = Keyword.fetch!(opts, :profile)
      dataset = Profiles.dataset_for(opts)

      case Profiles.opt_in_skip_reason(profile, opts) do
        nil -> run_local_profile(dataset, profile, opts)
        reason -> {:ok, ReportBuilder.skipped_report(profile, dataset, reason, opts)}
      end
    end
  end

  @doc """
  Runs one compatibility benchmark and writes JSON and Markdown reports.
  """
  @spec write_report(keyword()) :: :ok | {:error, term()}
  def write_report(opts \\ []) do
    runner =
      cond do
        Keyword.get(opts, :policy_sweep, false) -> &Sweeps.run_policy_sweep/1
        Keyword.get(opts, :label_threshold_sweep, false) -> &Sweeps.run_label_threshold_sweep/1
        Keyword.get(opts, :threshold_sweep, false) -> &Sweeps.run_threshold_sweep/1
        true -> &run/1
      end

    case runner.(opts) do
      {:ok, report} ->
        Report.write_pair(
          report,
          "eval/reports/#{report.run_id}.json",
          "eval/reports/#{report.run_id}.md"
        )

      {:error, {:missing_presidio_research_dataset, path, reason}} ->
        ReportBuilder.write_missing_dataset_report(opts, path, reason)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Runs separate reports for several profiles.
  """
  @spec write_reports(keyword()) :: :ok | {:error, term()}
  def write_reports(opts \\ []) do
    opts
    |> Keyword.get(:profiles, [Keyword.get(opts, :profile, ProductProfile.default())])
    |> Enum.reduce_while(:ok, fn profile, :ok ->
      case write_report(Keyword.put(opts, :profile, profile)) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp run_local_profile(dataset, profile, opts) do
    with {:ok, loaded, samples} <- Samples.load(dataset, profile, opts),
         opts <- ServingBuilder.maybe_put_privacy_filter_dataset_policy(opts, loaded, profile),
         {:ok, serving} <- ServingBuilder.build(profile, opts),
         {:ok, results} <- Samples.run(samples, profile, serving, opts) do
      metrics =
        results
        |> Samples.score(profile, opts)
        |> Map.put(:output_fingerprint_sha256, Samples.output_fingerprint(results))

      report_opts = Keyword.put(opts, :runtime_serving, serving)
      {:ok, ReportBuilder.build(loaded, samples, metrics, profile, report_opts)}
    else
      {:error, reason}
      when Profiles.is_real_ner(profile) or Profiles.is_gliner(profile) or
             Profiles.is_privacy_filter(profile) ->
        {:ok,
         ReportBuilder.skipped_report(
           profile,
           dataset,
           ReportBuilder.safe_compatibility_failure(profile, reason),
           opts
         )}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Runs a threshold sweep for a real local NER compatibility profile.
  """
  @spec run_threshold_sweep(keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate run_threshold_sweep(opts \\ []), to: Sweeps

  @doc """
  Runs a coordinate label-threshold sweep for a real local NER compatibility profile.
  """
  @spec run_label_threshold_sweep(keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate run_label_threshold_sweep(opts \\ []), to: Sweeps

  @doc """
  Runs a named policy sweep for a real local NER compatibility profile.
  """
  @spec run_policy_sweep(keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate run_policy_sweep(opts \\ []), to: Sweeps

  @doc false
  defdelegate policy_candidates(opts, profile, serving \\ nil), to: Candidates

  @doc false
  defdelegate label_threshold_candidates(opts, profile, serving \\ nil), to: Candidates

  @doc false
  defdelegate policy_candidate_opts(opts, candidate), to: Candidates

  @doc false
  defdelegate gliner_label_threshold_candidates(opts, profile), to: GLiNEROptions

  @doc false
  defdelegate policy_deltas(rows), to: PolicySelection

  @doc false
  defdelegate select_policy_row(rows, opts \\ []), to: PolicySelection

  @doc false
  @spec output_fingerprint([map()]) :: String.t()
  defdelegate output_fingerprint(results), to: Samples
end
