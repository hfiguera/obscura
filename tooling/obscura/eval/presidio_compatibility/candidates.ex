defmodule Obscura.Eval.PresidioCompatibility.Candidates do
  @moduledoc false

  @v18_tner_label_thresholds %{
    "PERSON" => 0.68,
    "ORG" => 0.98,
    "GPE" => 0.9,
    "LOC" => 0.92,
    "FAC" => 0.97
  }
  @v18_tner_context_gates %{"ORG" => 0.99, "LOC" => 0.96, "FAC" => 0.99}
  @v18_tner_context_required_labels ["FAC"]
  @v18_tner_negative_context_words %{
    "GPE" => [
      "account",
      "case",
      "code",
      "invoice",
      "order",
      "payment",
      "product",
      "reference",
      "ticket"
    ]
  }
  @v18_tner_negative_context_reject_labels ["GPE"]
  @v21_extended_gpe_negative_context [
    "account",
    "authorization",
    "case",
    "claim",
    "code",
    "confirmation",
    "id",
    "invoice",
    "member",
    "number",
    "order",
    "payment",
    "policy",
    "product",
    "reference",
    "shipment",
    "ticket",
    "tracking",
    "transaction"
  ]
  @v21_org_context_words [
    "affiliated with",
    "business",
    "company",
    "department",
    "employer",
    "hospital",
    "institution",
    "organization",
    "university",
    "work at",
    "works at"
  ]
  @v21_loc_context_words [
    "address",
    "city",
    "country",
    "county",
    "geography",
    "located",
    "location",
    "municipality",
    "province",
    "region",
    "residence",
    "state"
  ]
  @v21_fac_context_words [
    "airport",
    "branch",
    "building",
    "campus",
    "center",
    "centre",
    "clinic",
    "facility",
    "headquarters",
    "hospital",
    "office",
    "school",
    "station",
    "terminal",
    "university"
  ]
  @doc false
  def label_threshold_candidates(opts, profile, serving \\ nil) do
    base = base_label_thresholds(opts, profile, serving)
    values = Keyword.get(opts, :label_threshold_values) || default_label_threshold_values(profile)

    candidate_maps =
      [{:base, base}] ++
        Enum.flat_map(values, fn {label, label_values} ->
          Enum.map(label_values, fn value ->
            {label, Map.put(base, label, value)}
          end)
        end)

    candidate_maps
    |> Enum.map(fn {_label, thresholds} -> thresholds end)
    |> Enum.uniq()
  end

  @doc false
  def policy_candidates(opts, profile, serving \\ nil)

  def policy_candidates(opts, :hybrid_ner_tner_facebookai_org, _serving) do
    base_thresholds =
      opts
      |> base_label_thresholds(:hybrid_ner_tner_facebookai_org, nil)
      |> Map.merge(%{"PERSON" => 0.68, "GPE" => 0.9, "LOC" => 0.92, "FAC" => 0.97})

    base_policy = [
      ner_per_label_thresholds: Map.put(base_thresholds, "ORG", 0.98),
      ner_context_required_below_labels: %{"ORG" => 0.99},
      ner_context_words_by_label: %{"ORG" => @v21_org_context_words},
      ner_boundary_normalization: :none
    ]

    [
      policy_candidate(
        :facebookai_org_current,
        "Current FacebookAI organization-only policy used by the opt-in specialist profile.",
        base_policy
      ),
      policy_candidate(
        :facebookai_org_threshold_099,
        "Raise FacebookAI ORG threshold to reduce organization false positives.",
        Keyword.put(base_policy, :ner_per_label_thresholds, Map.put(base_thresholds, "ORG", 0.99))
      ),
      policy_candidate(
        :facebookai_org_threshold_0995,
        "Raise FacebookAI ORG threshold aggressively for precision-first organization detection.",
        Keyword.put(
          base_policy,
          :ner_per_label_thresholds,
          Map.put(base_thresholds, "ORG", 0.995)
        )
      ),
      policy_candidate(
        :facebookai_org_required_context_098,
        "Keep current ORG threshold but require organization context for every FacebookAI organization span.",
        Keyword.put(base_policy, :ner_context_required_labels, ["ORG"])
      ),
      policy_candidate(
        :facebookai_org_context_recall_096,
        "Lower FacebookAI ORG threshold only when organization context is required.",
        base_policy
        |> Keyword.put(:ner_per_label_thresholds, Map.put(base_thresholds, "ORG", 0.96))
        |> Keyword.put(:ner_context_required_labels, ["ORG"])
      ),
      policy_candidate(
        :facebookai_org_conflict_higher_confidence,
        "Resolve model overlaps by confidence to test whether overlapping FacebookAI organization spans should win only when they are more confident.",
        Keyword.put(base_policy, :conflict_strategy, :prefer_higher_confidence)
      ),
      policy_candidate(
        :facebookai_org_conflict_longer,
        "Resolve model overlaps by length to test whether longer TNER or FacebookAI spans reduce wrong-type overlap errors.",
        Keyword.put(base_policy, :conflict_strategy, :prefer_longer)
      )
    ]
  end

  def policy_candidates(_opts, :hybrid_ner_tner_jean_location, _serving) do
    [
      policy_candidate(
        :tner_jean_location_current,
        "TNER handles person/organization while Jean-Baptiste contributes only strict-threshold location spans.",
        []
      )
    ]
  end

  def policy_candidates(_opts, :hybrid_ner_tner_jean_location_cascade, _serving) do
    [
      policy_candidate(
        :cascade_disabled,
        "TNER-only control matching the balanced model policy.",
        cascade_trigger: :never,
        cascade_secondary_threshold: 0.995,
        cascade_context_policy: :none
      ),
      policy_candidate(
        :cascade_missing_0995,
        "Run Jean-Baptiste only when TNER returns no accepted location.",
        cascade_trigger: :missing,
        cascade_secondary_threshold: 0.995,
        cascade_context_policy: :none
      ),
      policy_candidate(
        :cascade_missing_0999,
        "Use a precision-first Jean-Baptiste threshold when TNER misses location.",
        cascade_trigger: :missing,
        cascade_secondary_threshold: 0.999,
        cascade_context_policy: :none
      ),
      policy_candidate(
        :cascade_missing_context_0995,
        "Require strong location context for Jean-Baptiste recovery spans.",
        cascade_trigger: :missing,
        cascade_secondary_threshold: 0.995,
        cascade_context_policy: :strong
      ),
      policy_candidate(
        :cascade_uncertain_context_0995,
        "Run on missing or uncertain TNER locations and retain contextual or overlapping Jean-Baptiste spans.",
        cascade_trigger: :missing_or_uncertain,
        cascade_uncertainty_threshold: 0.97,
        cascade_secondary_threshold: 0.995,
        cascade_context_policy: :strong_or_overlap
      ),
      policy_candidate(
        :cascade_always_context_0995,
        "Always compare Jean-Baptiste but retain only contextual or overlapping location spans.",
        cascade_trigger: :always,
        cascade_secondary_threshold: 0.995,
        cascade_context_policy: :strong_or_overlap
      )
    ]
  end

  def policy_candidates(opts, profile, serving) do
    base_thresholds =
      opts
      |> base_label_thresholds(profile, serving)
      |> Map.merge(@v18_tner_label_thresholds)

    base_policy = [
      ner_per_label_thresholds: base_thresholds,
      ner_context_required_below_labels: @v18_tner_context_gates,
      ner_context_required_labels: @v18_tner_context_required_labels,
      ner_negative_context_words_by_label: @v18_tner_negative_context_words,
      ner_negative_context_reject_labels: @v18_tner_negative_context_reject_labels,
      ner_boundary_normalization: :none
    ]

    [
      policy_candidate(
        :v18_train_selected,
        "V18 train-selected TNER policy used as the baseline.",
        base_policy
      ),
      policy_candidate(
        :org_context_recall,
        "Lower ORG only when context gating can reject weaker organization spans.",
        Keyword.merge(base_policy,
          ner_per_label_thresholds: Map.put(base_thresholds, "ORG", 0.96),
          ner_context_required_below_labels: Map.merge(@v18_tner_context_gates, %{"ORG" => 0.99}),
          ner_context_words_by_label: %{"ORG" => @v21_org_context_words}
        )
      ),
      policy_candidate(
        :gpe_negative_context_extended,
        "Keep GPE threshold conservative but reject more account/reference-like GPE false positives.",
        Keyword.merge(base_policy,
          ner_negative_context_words_by_label: %{
            "GPE" => @v21_extended_gpe_negative_context
          },
          ner_negative_context_reject_labels: ["GPE"]
        )
      ),
      policy_candidate(
        :loc_context_recall,
        "Lower LOC with a stronger label-specific context gate for location recall.",
        Keyword.merge(base_policy,
          ner_per_label_thresholds: Map.put(base_thresholds, "LOC", 0.88),
          ner_context_required_below_labels: Map.merge(@v18_tner_context_gates, %{"LOC" => 0.96}),
          ner_context_words_by_label: %{"LOC" => @v21_loc_context_words}
        )
      ),
      policy_candidate(
        :fac_required_context_balanced,
        "Lower FAC while continuing to require strong facility context.",
        Keyword.merge(base_policy,
          ner_per_label_thresholds: Map.put(base_thresholds, "FAC", 0.92),
          ner_context_required_labels: ["FAC"],
          ner_context_required_below_labels: Map.merge(@v18_tner_context_gates, %{"FAC" => 0.99}),
          ner_context_words_by_label: %{"FAC" => @v21_fac_context_words},
          ner_weak_context_words_by_label: %{"FAC" => ["in"]}
        )
      ),
      policy_candidate(
        :boundary_conservative,
        "Enable conservative model boundary normalization to test exact-span improvement.",
        Keyword.merge(base_policy, ner_boundary_normalization: :conservative)
      ),
      policy_candidate(
        :organization_suffix_expansion,
        "Expand model-predicted organization spans through approved organization suffix tokens.",
        Keyword.merge(base_policy,
          ner_model_postprocessors: [:organization_suffix_expansion]
        )
      ),
      policy_candidate(
        :location_suffix_expansion,
        "Expand model-predicted location/facility spans through approved location suffix tokens.",
        Keyword.merge(base_policy,
          ner_model_postprocessors: [:location_suffix_expansion]
        )
      ),
      policy_candidate(
        :open_class_suffix_expansion,
        "Expand model-predicted organization and location spans through approved suffix tokens.",
        Keyword.merge(base_policy,
          ner_model_postprocessors: [
            :organization_suffix_expansion,
            :location_suffix_expansion
          ]
        )
      ),
      policy_candidate(
        :presidio_character_chunking,
        "Run real local NER with Presidio-style character chunks and overlap, then recombine byte offsets.",
        Keyword.merge(base_policy,
          ner_model_chunking: :character,
          ner_model_chunk_size: 400,
          ner_model_chunk_overlap: 40
        )
      ),
      policy_candidate(
        :guarded_high_recall,
        "Opt-in high-recall candidate guarded by context and extended negative GPE filtering.",
        Keyword.merge(base_policy,
          ner_per_label_thresholds: %{
            "PERSON" => 0.68,
            "ORG" => 0.95,
            "GPE" => 0.86,
            "LOC" => 0.88,
            "FAC" => 0.92
          },
          ner_context_required_below_labels: %{"ORG" => 0.99, "LOC" => 0.96, "FAC" => 0.99},
          ner_context_required_labels: ["FAC"],
          ner_context_words_by_label: %{
            "ORG" => @v21_org_context_words,
            "LOC" => @v21_loc_context_words,
            "FAC" => @v21_fac_context_words
          },
          ner_weak_context_words_by_label: %{"FAC" => ["in"]},
          ner_negative_context_words_by_label: %{
            "GPE" => @v21_extended_gpe_negative_context
          },
          ner_negative_context_reject_labels: ["GPE"]
        )
      )
    ]
  end

  defp policy_candidate(name, description, opts) do
    %{name: name, description: description, opts: opts}
  end

  @doc false
  def policy_candidate_opts(opts, %{opts: candidate_opts}) do
    Keyword.merge(opts, candidate_opts)
  end

  def policy_candidate_summary(%{name: name, description: description, opts: opts}) do
    %{
      policy_name: name,
      policy_description: description,
      per_label_thresholds: Keyword.get(opts, :ner_per_label_thresholds, %{}),
      context_required_below_labels: Keyword.get(opts, :ner_context_required_below_labels, %{}),
      context_required_labels: Keyword.get(opts, :ner_context_required_labels, []),
      context_words_by_label: Keyword.get(opts, :ner_context_words_by_label, %{}),
      weak_context_words_by_label: Keyword.get(opts, :ner_weak_context_words_by_label, %{}),
      negative_context_words_by_label:
        Keyword.get(opts, :ner_negative_context_words_by_label, %{}),
      negative_context_reject_labels: Keyword.get(opts, :ner_negative_context_reject_labels, []),
      conflict_strategy: Keyword.get(opts, :conflict_strategy, :default),
      boundary_normalization: Keyword.get(opts, :ner_boundary_normalization, :none),
      model_postprocessors: Keyword.get(opts, :ner_model_postprocessors, []),
      model_chunking: Keyword.get(opts, :ner_model_chunking, :none),
      model_chunk_size: Keyword.get(opts, :ner_model_chunk_size, 400),
      model_chunk_overlap: Keyword.get(opts, :ner_model_chunk_overlap, 40),
      cascade_trigger: Keyword.get(opts, :cascade_trigger),
      cascade_context_policy: Keyword.get(opts, :cascade_context_policy),
      cascade_uncertainty_threshold: Keyword.get(opts, :cascade_uncertainty_threshold),
      cascade_secondary_threshold: Keyword.get(opts, :cascade_secondary_threshold)
    }
  end

  defp base_label_thresholds(opts, profile, serving) do
    Keyword.get(opts, :ner_per_label_thresholds) ||
      model_label_thresholds(serving) ||
      case profile do
        :hybrid_ner_tner_high_recall ->
          %{"PERSON" => 0.7, "ORG" => 0.95, "GPE" => 0.84, "LOC" => 0.88, "FAC" => 0.92}

        _profile ->
          %{"PERSON" => 0.72, "ORG" => 0.98, "GPE" => 0.9, "LOC" => 0.92, "FAC" => 0.97}
      end
  end

  defp model_label_thresholds(%{model_spec: %{policy: policy}}) when is_list(policy) do
    Keyword.get(policy, :per_label_thresholds)
  end

  defp model_label_thresholds(_serving), do: nil

  defp default_label_threshold_values(:hybrid_ner_tner_high_recall) do
    %{
      "PERSON" => [0.68, 0.7, 0.72],
      "ORG" => [0.92, 0.95, 0.98],
      "GPE" => [0.8, 0.84, 0.88],
      "LOC" => [0.84, 0.88, 0.92],
      "FAC" => [0.88, 0.92, 0.97]
    }
  end

  defp default_label_threshold_values(_profile) do
    %{
      "PERSON" => [0.68, 0.72, 0.76],
      "ORG" => [0.95, 0.98],
      "GPE" => [0.84, 0.9],
      "LOC" => [0.88, 0.92],
      "FAC" => [0.92, 0.97]
    }
  end

  def organization_context_words, do: @v21_org_context_words
end
