defmodule Obscura.Eval.PresidioCompatibility.Sweeps do
  @moduledoc false

  alias Obscura.Eval.PresidioCompatibility.Candidates
  alias Obscura.Eval.PresidioCompatibility.GLiNEROptions
  alias Obscura.Eval.PresidioCompatibility.PolicySelection
  alias Obscura.Eval.PresidioCompatibility.Profiles
  alias Obscura.Eval.PresidioCompatibility.ReportBuilder
  alias Obscura.Eval.PresidioCompatibility.Samples
  alias Obscura.Eval.PresidioCompatibility.ServingBuilder

  require Profiles

  @default_thresholds [0.6, 0.7, 0.8, 0.9]

  def run_threshold_sweep(opts), do: run(:threshold, opts)
  def run_label_threshold_sweep(opts), do: run(:label_threshold, opts)
  def run_policy_sweep(opts), do: run(:policy, opts)

  defp run(mode, opts) do
    with {:ok, opts} <- Profiles.normalize(opts) do
      profile = Keyword.fetch!(opts, :profile)
      dataset = Profiles.dataset_for(opts)

      case sweep_mode(mode, profile, opts) do
        {:ok, selected} -> execute(selected, profile, dataset, opts)
        {:skip, reason} -> {:ok, ReportBuilder.skipped_report(profile, dataset, reason, opts)}
      end
    end
  end

  defp sweep_mode(mode, profile, opts) when mode != :policy and Profiles.is_gliner(profile) do
    if Profiles.gliner_ortex_opt_in?(opts),
      do: {:ok, :gliner_label_threshold},
      else: {:skip, "GLiNER opt-in missing."}
  end

  defp sweep_mode(mode, profile, opts) when Profiles.is_real_ner(profile) do
    if Profiles.real_model_opt_in?(opts),
      do: {:ok, mode},
      else: {:skip, "Real local model opt-in missing."}
  end

  defp sweep_mode(mode, _profile, _opts) do
    label =
      Map.fetch!(
        %{threshold: "Threshold", label_threshold: "Label-threshold", policy: "Policy"},
        mode
      )

    {:skip, "#{label} sweeps are currently defined for real local NER profiles only."}
  end

  defp execute(mode, profile, dataset, opts) do
    with {:ok, loaded, samples} <- Samples.load(dataset, profile, opts),
         {:ok, serving} <- ServingBuilder.build(profile, opts),
         {:ok, metrics, summary} <-
           evaluate(mode, profile, serving, opts, &score(samples, profile, serving, &1)) do
      report_opts = Keyword.merge(opts, threshold_sweep_data: summary, runtime_serving: serving)
      {:ok, ReportBuilder.build(loaded, samples, metrics, profile, report_opts)}
    else
      {:error, _reason} ->
        {:ok, ReportBuilder.skipped_report(profile, dataset, failure_message(mode), opts)}
    end
  end

  defp score(samples, profile, serving, opts) do
    with {:ok, results} <- Samples.run(samples, profile, serving, opts) do
      {:ok, Samples.score(results, profile, opts)}
    end
  end

  defp failure_message(:gliner_label_threshold),
    do: "GLiNER label-threshold sweep failed during execution."

  defp failure_message(:label_threshold),
    do: "Real local model label-threshold sweep failed during execution."

  defp failure_message(:threshold),
    do: "Real local model threshold sweep failed during execution."

  defp failure_message(:policy), do: "Real local model policy sweep failed during execution."

  # Candidate order determines both the baseline for deltas and the winner of ties.
  def evaluate(mode, profile, serving, opts, score) do
    mode
    |> candidates(profile, serving, opts)
    |> Enum.reduce_while({:ok, []}, fn candidate, {:ok, rows} ->
      {run_opts, fields} = configure(mode, candidate, opts)

      case score.(run_opts) do
        {:ok, metrics} ->
          row =
            metrics
            |> PolicySelection.metric_summary(mode)
            |> Map.merge(fields)
            |> Map.put(:metrics, metrics)

          {:cont, {:ok, [row | rows]}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, rows} -> summarize(mode, Enum.reverse(rows), opts)
      {:error, reason} -> {:error, reason}
    end
  end

  defp candidates(:threshold, _profile, _serving, opts),
    do: Enum.map(Keyword.get(opts, :thresholds, @default_thresholds), &(&1 / 1))

  defp candidates(:label_threshold, profile, serving, opts),
    do: Candidates.label_threshold_candidates(opts, profile, serving)

  defp candidates(:gliner_label_threshold, profile, _serving, opts),
    do: GLiNEROptions.gliner_label_threshold_candidates(opts, profile)

  defp candidates(:policy, profile, serving, opts),
    do: Candidates.policy_candidates(opts, profile, serving)

  defp configure(:threshold, threshold, opts) do
    thresholds = %{person: threshold, location: threshold, organization: max(threshold, 0.85)}

    run_opts =
      opts
      |> Keyword.put(:ner_score_threshold, threshold)
      |> Keyword.put(:ner_per_entity_thresholds, thresholds)

    {run_opts, %{score_threshold: threshold, per_entity_thresholds: thresholds}}
  end

  defp configure(:label_threshold, thresholds, opts) do
    {Keyword.put(opts, :ner_per_label_thresholds, thresholds),
     %{score_threshold: opts[:ner_score_threshold], per_label_thresholds: thresholds}}
  end

  defp configure(:gliner_label_threshold, thresholds, opts) do
    {Keyword.put(opts, :gliner_per_label_thresholds, thresholds),
     %{
       score_threshold: Keyword.get(opts, :gliner_threshold, 0.5),
       per_label_thresholds: thresholds
     }}
  end

  defp configure(:policy, candidate, opts) do
    {Candidates.policy_candidate_opts(opts, candidate),
     Candidates.policy_candidate_summary(candidate)}
  end

  defp summarize(:policy, rows, opts) do
    rows = PolicySelection.policy_deltas(rows)
    best = PolicySelection.select_policy_row(rows, opts)

    summary(rows, best, %{
      mode: :policy,
      selection_objective: PolicySelection.policy_selection_objective(opts),
      selection_constraints: PolicySelection.policy_selection_constraints(opts)
    })
  end

  # The original scalar sweep has no mode field and always ranks by global F1.
  defp summarize(:threshold, rows, _opts), do: summary(rows, best_threshold_row(rows), %{})

  defp summarize(mode, rows, opts) do
    best =
      case Keyword.get(opts, :policy_selection_objective) do
        nil -> best_threshold_row(rows)
        _objective -> PolicySelection.select_policy_row(rows, opts)
      end

    summary(rows, best, %{mode: mode})
  end

  defp summary(rows, best, metadata) do
    data =
      Map.merge(metadata, %{
        rows: Enum.map(rows, &Map.delete(&1, :metrics)),
        best: Map.delete(best, :metrics)
      })

    {:ok, best.metrics, data}
  end

  defp best_threshold_row(rows) do
    Enum.max_by(rows, fn row ->
      {Map.get(row, :f1) || -1.0, Map.get(row, :recall) || -1.0, Map.get(row, :precision) || -1.0}
    end)
  end
end
