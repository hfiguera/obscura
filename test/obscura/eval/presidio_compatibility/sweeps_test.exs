defmodule Obscura.Eval.PresidioCompatibility.SweepsTest do
  use ExUnit.Case, async: true

  alias Obscura.Eval.PresidioCompatibility
  alias Obscura.Eval.PresidioCompatibility.Sweeps

  test "scalar thresholds preserve input order, the organization floor and first-winner ties" do
    opts = [thresholds: [0.7, 0.6, 0.9]]

    score = fn run ->
      threshold = run[:ner_score_threshold]

      {:ok,
       %{
         f1: 0.5,
         recall: 0.5,
         precision: 0.5,
         strict: %{f1: threshold},
         redaction_coverage: %{fully_covered_rate: threshold},
         chosen: threshold
       }}
    end

    assert {:ok, %{chosen: 0.7}, summary} =
             Sweeps.evaluate(:threshold, :hybrid_ner_org, nil, opts, score)

    assert Enum.map(summary.rows, & &1.score_threshold) == opts[:thresholds]
    assert Enum.map(summary.rows, & &1.per_entity_thresholds.organization) == [0.85, 0.85, 0.9]
    assert summary.best == hd(summary.rows)
    assert summary.best.strict.f1 == 0.7
    assert summary.best.redaction_coverage.fully_covered_rate == 0.7
    assert List.last(summary.rows).redaction_coverage.fully_covered_rate == 0.9
    assert List.last(summary.rows).strict.f1 == 0.9
    refute Map.has_key?(summary, :mode)
    refute Enum.any?(summary.rows, &Map.has_key?(&1, :metrics))
    refute Map.has_key?(summary.best, :chosen)
  end

  test "label sweeps use the correct option and respect entity-specific selection" do
    for {mode, profile, key, label} <- [
          {:label_threshold, :hybrid_ner_org, :ner_per_label_thresholds, "ORG"},
          {:gliner_label_threshold, :hybrid_gliner_ortex, :gliner_per_label_thresholds,
           "organization"}
        ] do
      opts = [
        {key, %{label => 0.5}},
        label_threshold_values: %{label => [0.9]},
        policy_selection_objective: :organization_f1
      ]

      score = fn run ->
        threshold = Keyword.fetch!(run, key)[label]
        {:ok, %{f1: 1 - threshold, per_entity: %{organization: %{f1: threshold}}}}
      end

      assert {:ok, selected, %{mode: ^mode, rows: [_, _], best: best}} =
               Sweeps.evaluate(mode, profile, nil, opts, score)

      assert selected.per_entity.organization.f1 == 0.9
      assert best.per_label_thresholds == %{label => 0.9}
      refute Map.has_key?(best, :metrics)
    end
  end

  test "policy sweeps retain the baseline, constraints and candidate deltas" do
    profile = :hybrid_ner_tner_conservative
    opts = [policy_fp_cap: 1]
    candidates = PresidioCompatibility.policy_candidates(opts, profile)
    baseline = Enum.find(candidates, &(&1.name == :v18_train_selected))

    score = fn run ->
      if run == PresidioCompatibility.policy_candidate_opts(opts, baseline) do
        {:ok, %{f1: 0.5, false_positives: 0}}
      else
        {:ok, %{f1: 0.75, false_positives: 2}}
      end
    end

    assert {:ok, %{f1: 0.5}, summary} = Sweeps.evaluate(:policy, profile, nil, opts, score)
    assert summary.mode == :policy
    assert summary.selection_objective == :global_f1_under_fp_cap
    assert summary.selection_constraints.fp_cap == 1
    assert summary.best.delta_from_baseline.global.f1 == 0.0
    assert Enum.any?(summary.rows, &(&1.delta_from_baseline.global.f1 == 0.25))
    assert Enum.map(summary.rows, & &1.policy_name) == Enum.map(candidates, & &1.name)
  end

  test "a failed candidate stops the sweep without returning a partial result" do
    score = fn run ->
      case Keyword.fetch!(run, :ner_score_threshold) do
        0.6 -> {:ok, %{f1: 1.0}}
        0.7 -> {:error, :failed}
        _ -> flunk("scored a candidate after failure")
      end
    end

    assert {:error, :failed} = Sweeps.evaluate(:threshold, :hybrid_ner_org, nil, [], score)
  end
end
