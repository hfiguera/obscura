defmodule Obscura.Eval.PresidioCompatibility.NEROptions do
  @moduledoc false

  alias Obscura.Eval.PresidioCompatibility.Candidates
  alias Obscura.Recognizer.NER.LocationGate

  def maybe_tner_person_organization_opts(%{primary: nil}, _opts), do: nil

  def maybe_tner_person_organization_opts(%{primary: primary}, opts),
    do: tner_person_organization_opts(primary, opts)

  def maybe_tner_cascade_primary_opts(%{primary: nil}, _opts), do: nil

  def maybe_tner_cascade_primary_opts(%{primary: primary}, opts),
    do: tner_cascade_primary_opts(primary, opts)

  def maybe_jean_baptiste_location_opts(%{location: nil}, _opts), do: nil

  def maybe_jean_baptiste_location_opts(%{location: location}, opts),
    do: jean_baptiste_location_opts(location, opts)

  def maybe_gated_jean_baptiste_location_opts(%{location: nil}, _opts), do: nil

  def maybe_gated_jean_baptiste_location_opts(%{location: location}, opts),
    do: gated_jean_baptiste_location_opts(location, opts)

  def hybrid_ner_opts(profile, serving, opts) do
    serving.model_spec.policy
    |> Keyword.put(:label_map, serving.model_spec.label_map)
    |> Keyword.put_new(:aggregation_strategy, serving.model_spec.aggregation)
    |> Keyword.put_new(:alignment_mode, :expand)
    |> Keyword.put_new(:score_threshold, 0.7)
    |> maybe_put_profile_ner_policy(profile)
    |> maybe_put_score_threshold(opts)
    |> maybe_put_per_entity_thresholds(opts)
    |> maybe_put_per_label_thresholds(opts)
    |> maybe_put_context_required_labels(opts)
    |> maybe_put_context_required_below_labels(opts)
    |> maybe_put_context_words_by_label(opts)
    |> maybe_put_weak_context_words_by_label(opts)
    |> maybe_put_negative_context_words_by_label(opts)
    |> maybe_put_negative_context_reject_labels(opts)
    |> maybe_put_low_score_labels(opts)
    |> maybe_put_boundary_normalization(opts)
    |> maybe_put_model_postprocessors(opts)
    |> maybe_put_model_chunking(opts)
    |> maybe_enable_organization(profile)
  end

  def tner_primary_opts(serving, opts) do
    :hybrid_ner_tner_conservative
    |> hybrid_ner_opts(serving, opts)
    |> Keyword.put(:serving, serving)
    |> Keyword.put(:entities, [:person, :location])
  end

  defp tner_person_organization_opts(serving, opts) do
    :hybrid_ner_tner_conservative
    |> hybrid_ner_opts(serving, opts)
    |> Keyword.put(:serving, serving)
    |> Keyword.put(:entities, [:person, :organization])
  end

  defp tner_cascade_primary_opts(serving, opts) do
    :hybrid_ner_tner_conservative
    |> hybrid_ner_opts(serving, opts)
    |> Keyword.put(:serving, serving)
    |> Keyword.put(:entities, [:person, :organization, :location])
  end

  defp jean_baptiste_location_opts(serving, opts) do
    serving.model_spec.policy
    |> Keyword.put(:serving, serving)
    |> Keyword.put(:label_map, serving.model_spec.label_map)
    |> Keyword.put_new(:aggregation_strategy, serving.model_spec.aggregation)
    |> Keyword.put_new(:alignment_mode, :expand)
    |> Keyword.put_new(:score_threshold, 0.7)
    |> Keyword.put(:entities, [:location])
    |> Keyword.put(:per_label_thresholds, %{"LOC" => jean_baptiste_location_threshold(opts)})
    |> Keyword.put(:boundary_normalization, Keyword.get(opts, :ner_boundary_normalization, :none))
    |> maybe_put_context_required_labels(opts)
    |> maybe_put_context_required_below_labels(opts)
    |> maybe_put_context_words_by_label(opts)
    |> maybe_put_weak_context_words_by_label(opts)
    |> maybe_put_negative_context_words_by_label(opts)
    |> maybe_put_negative_context_reject_labels(opts)
    |> maybe_put_model_postprocessors(opts)
    |> maybe_put_model_chunking(opts)
  end

  defp gated_jean_baptiste_location_opts(serving, opts) do
    serving
    |> jean_baptiste_location_opts(opts)
    |> Keyword.put(:secondary_gate, {LocationGate, :run?})
  end

  defp jean_baptiste_location_threshold(opts) do
    thresholds = Keyword.get(opts, :ner_per_label_thresholds, %{})

    Keyword.get(
      opts,
      :cascade_secondary_threshold,
      Map.get(thresholds, "JEAN_LOC", Map.get(thresholds, "LOC", 0.995))
    )
  end

  def cascade_opts(opts) do
    [
      cascade_trigger: Keyword.get(opts, :cascade_trigger, :missing),
      cascade_context_policy: Keyword.get(opts, :cascade_context_policy, :none),
      cascade_uncertainty_threshold: Keyword.get(opts, :cascade_uncertainty_threshold, 0.97),
      cascade_observer: Keyword.get(opts, :cascade_observer)
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  def facebookai_organization_opts(serving, opts) do
    serving.model_spec.policy
    |> Keyword.put(:serving, serving)
    |> Keyword.put(:label_map, serving.model_spec.label_map)
    |> Keyword.put_new(:aggregation_strategy, serving.model_spec.aggregation)
    |> Keyword.put_new(:alignment_mode, :expand)
    |> Keyword.put_new(:score_threshold, 0.7)
    |> Keyword.put(:entities, [:organization])
    |> Keyword.put(:per_label_thresholds, %{"ORG" => facebookai_org_threshold(opts)})
    |> Keyword.put(:context_required_below_labels, %{"ORG" => 0.99})
    |> Keyword.put(:context_words_by_label, %{"ORG" => Candidates.organization_context_words()})
    |> Keyword.put(:boundary_normalization, Keyword.get(opts, :ner_boundary_normalization, :none))
    |> maybe_put_per_label_thresholds(opts)
    |> maybe_put_context_required_labels(opts)
    |> maybe_put_context_required_below_labels(opts)
    |> maybe_put_context_words_by_label(opts)
    |> maybe_put_weak_context_words_by_label(opts)
    |> maybe_put_negative_context_words_by_label(opts)
    |> maybe_put_negative_context_reject_labels(opts)
    |> maybe_put_model_postprocessors(opts)
    |> maybe_put_model_chunking(opts)
  end

  defp facebookai_org_threshold(opts) do
    thresholds = Keyword.get(opts, :ner_per_label_thresholds, %{})

    Map.get(thresholds, "FACEBOOKAI_ORG", Map.get(thresholds, "ORG", 0.98))
  end

  def real_ner_opts(serving, opts) do
    serving.model_spec.policy
    |> Keyword.put(:label_map, serving.model_spec.label_map)
    |> Keyword.put_new(:aggregation_strategy, serving.model_spec.aggregation)
    |> Keyword.put_new(:alignment_mode, :expand)
    |> Keyword.put_new(:score_threshold, 0.7)
    |> maybe_put_score_threshold(opts)
    |> maybe_put_per_entity_thresholds(opts)
    |> maybe_put_per_label_thresholds(opts)
    |> maybe_put_context_required_labels(opts)
    |> maybe_put_context_required_below_labels(opts)
    |> maybe_put_context_words_by_label(opts)
    |> maybe_put_weak_context_words_by_label(opts)
    |> maybe_put_negative_context_words_by_label(opts)
    |> maybe_put_negative_context_reject_labels(opts)
    |> maybe_put_low_score_labels(opts)
    |> maybe_put_boundary_normalization(opts)
    |> maybe_put_model_postprocessors(opts)
    |> maybe_put_model_chunking(opts)
  end

  defp maybe_put_profile_ner_policy(ner_opts, :hybrid_ner_tner_high_recall) do
    ner_opts
    |> Keyword.put(:per_label_thresholds, %{
      "PERSON" => 0.7,
      "ORG" => 0.95,
      "GPE" => 0.84,
      "LOC" => 0.88,
      "FAC" => 0.92
    })
    |> Keyword.put(:context_required_labels, [])
    |> Keyword.put(:context_required_below_labels, %{
      "ORG" => 0.98,
      "LOC" => 0.94,
      "FAC" => 0.97
    })
  end

  defp maybe_put_profile_ner_policy(ner_opts, _profile), do: ner_opts

  defp maybe_put_score_threshold(ner_opts, opts) do
    case Keyword.fetch(opts, :ner_score_threshold) do
      {:ok, threshold} -> Keyword.put(ner_opts, :score_threshold, threshold)
      :error -> ner_opts
    end
  end

  defp maybe_put_per_entity_thresholds(ner_opts, opts) do
    case Keyword.get(opts, :ner_per_entity_thresholds) do
      thresholds when is_map(thresholds) or is_list(thresholds) ->
        Keyword.put(ner_opts, :per_entity_thresholds, thresholds)

      _none ->
        ner_opts
    end
  end

  defp maybe_put_per_label_thresholds(ner_opts, opts) do
    case Keyword.get(opts, :ner_per_label_thresholds) do
      thresholds when is_map(thresholds) or is_list(thresholds) ->
        Keyword.put(ner_opts, :per_label_thresholds, thresholds)

      _none ->
        ner_opts
    end
  end

  defp maybe_put_context_required_below_labels(ner_opts, opts) do
    case Keyword.get(opts, :ner_context_required_below_labels) do
      thresholds when is_map(thresholds) or is_list(thresholds) ->
        Keyword.put(ner_opts, :context_required_below_labels, thresholds)

      _none ->
        ner_opts
    end
  end

  defp maybe_put_context_required_labels(ner_opts, opts) do
    case Keyword.get(opts, :ner_context_required_labels) do
      labels when is_list(labels) -> Keyword.put(ner_opts, :context_required_labels, labels)
      _none -> ner_opts
    end
  end

  defp maybe_put_context_words_by_label(ner_opts, opts) do
    case Keyword.get(opts, :ner_context_words_by_label) do
      words when is_map(words) -> Keyword.put(ner_opts, :context_words_by_label, words)
      _none -> ner_opts
    end
  end

  defp maybe_put_weak_context_words_by_label(ner_opts, opts) do
    case Keyword.get(opts, :ner_weak_context_words_by_label) do
      words when is_map(words) -> Keyword.put(ner_opts, :weak_context_words_by_label, words)
      _none -> ner_opts
    end
  end

  defp maybe_put_negative_context_words_by_label(ner_opts, opts) do
    case Keyword.get(opts, :ner_negative_context_words_by_label) do
      words when is_map(words) -> Keyword.put(ner_opts, :negative_context_words_by_label, words)
      _none -> ner_opts
    end
  end

  defp maybe_put_negative_context_reject_labels(ner_opts, opts) do
    case Keyword.get(opts, :ner_negative_context_reject_labels) do
      labels when is_list(labels) ->
        Keyword.put(ner_opts, :negative_context_reject_labels, labels)

      _none ->
        ner_opts
    end
  end

  defp maybe_put_low_score_labels(ner_opts, opts) do
    case Keyword.get(opts, :ner_low_score_labels) do
      labels when is_list(labels) -> Keyword.put(ner_opts, :low_score_labels, labels)
      _none -> ner_opts
    end
  end

  defp maybe_put_boundary_normalization(ner_opts, opts) do
    case Keyword.get(opts, :ner_boundary_normalization) do
      mode when mode in [:none, :conservative] ->
        Keyword.put(ner_opts, :boundary_normalization, mode)

      _none ->
        ner_opts
    end
  end

  defp maybe_put_model_postprocessors(ner_opts, opts) do
    case Keyword.get(opts, :ner_model_postprocessors) do
      postprocessors when is_list(postprocessors) ->
        Keyword.put(ner_opts, :model_postprocessors, postprocessors)

      _none ->
        ner_opts
    end
  end

  defp maybe_put_model_chunking(ner_opts, opts) do
    ner_opts
    |> maybe_put_model_chunking_mode(opts)
    |> maybe_put_model_chunk_number(opts, :ner_model_chunk_size, :model_chunk_size)
    |> maybe_put_model_chunk_number(opts, :ner_model_chunk_overlap, :model_chunk_overlap)
  end

  defp maybe_put_model_chunking_mode(ner_opts, opts) do
    case Keyword.get(opts, :ner_model_chunking) do
      mode when mode in [:none, :character] -> Keyword.put(ner_opts, :model_chunking, mode)
      _none -> ner_opts
    end
  end

  defp maybe_put_model_chunk_number(ner_opts, opts, opt_key, ner_key) do
    case Keyword.get(opts, opt_key) do
      value when is_integer(value) -> Keyword.put(ner_opts, ner_key, value)
      _none -> ner_opts
    end
  end

  defp maybe_enable_organization(opts, profile)
       when profile in [
              :hybrid_ner_balanced,
              :hybrid_ner_org,
              :hybrid_ner_org_high_recall,
              :hybrid_ner_tner_high_recall
            ],
       do: Keyword.put(opts, :labels_to_ignore, [])

  defp maybe_enable_organization(opts, _profile), do: opts
end
