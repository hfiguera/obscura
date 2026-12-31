defmodule Obscura.Eval.PresidioCompatibility.Profiles do
  @moduledoc false

  alias Obscura.Eval.Profile
  alias Obscura.Profile, as: ProductProfile

  @default_smoke_dataset :generated_small
  @default_full_dataset :synth_dataset_v2
  @real_model_profiles [
    :real_ner,
    :hybrid_ner,
    :hybrid_ner_conservative,
    :hybrid_ner_balanced,
    :hybrid_ner_org,
    :hybrid_ner_org_high_recall,
    :hybrid_ner_dbmdz_conservative,
    :hybrid_ner_tner_conservative,
    :hybrid_ner_tner_high_recall,
    :hybrid_ner_tner_facebookai_org,
    :hybrid_ner_tner_jean_location,
    :hybrid_ner_tner_jean_location_gated,
    :hybrid_ner_tner_jean_location_cascade,
    :hybrid_ner_bigmed_conservative
  ]
  @gliner_ortex_profiles [:gliner_ortex, :hybrid_gliner_ortex, :hybrid_gliner_urchade]
  @gliner_native_profiles [:hybrid_gliner_urchade_native]
  @gliner_profiles @gliner_ortex_profiles ++ @gliner_native_profiles
  @privacy_filter_profiles [:privacy_filter_native, :hybrid_privacy_filter_native]

  defguard is_real_ner(profile) when profile in @real_model_profiles
  defguard is_gliner(profile) when profile in @gliner_profiles
  defguard is_gliner_ortex(profile) when profile in @gliner_ortex_profiles
  defguard is_gliner_native(profile) when profile in @gliner_native_profiles
  defguard is_privacy_filter(profile) when profile in @privacy_filter_profiles

  def opt_in_skip_reason(profile, opts) when profile in @gliner_native_profiles do
    if gliner_native_opt_in?(opts), do: nil, else: "Native GLiNER opt-in missing."
  end

  def opt_in_skip_reason(profile, opts) when profile in @gliner_ortex_profiles do
    if gliner_ortex_opt_in?(opts), do: nil, else: "GLiNER Ortex opt-in missing."
  end

  def opt_in_skip_reason(profile, opts) when profile in @privacy_filter_profiles do
    cond do
      not privacy_filter_opt_in?(opts) ->
        "Native privacy-filter opt-in missing."

      is_nil(privacy_filter_checkpoint(opts)) ->
        "Native privacy-filter checkpoint missing. Set OBSCURA_PRIVACY_FILTER_CHECKPOINT or pass :privacy_filter_checkpoint."

      true ->
        nil
    end
  end

  def opt_in_skip_reason(profile, opts) when profile in @real_model_profiles do
    if real_model_opt_in?(opts), do: nil, else: "Real local model opt-in missing."
  end

  def opt_in_skip_reason(_profile, _opts), do: nil

  def profile_group_label(profile) when profile in @privacy_filter_profiles,
    do: "Native privacy-filter"

  def profile_group_label(profile) when profile in @gliner_ortex_profiles, do: "GLiNER Ortex"
  def profile_group_label(profile) when profile in @gliner_native_profiles, do: "GLiNER Native"
  def profile_group_label(_profile), do: "Real local model"

  def requested_entities(profile, opts) do
    supported = Profile.supported_entities(profile)

    case Keyword.get(opts, :entities) do
      nil ->
        supported

      entities when is_list(entities) ->
        Enum.filter(entities, &(&1 in supported))
    end
  end

  def privacy_filter_label_map_mode(opts),
    do: Keyword.get(opts, :privacy_filter_label_map_mode, :presidio_research)

  def dataset_for(opts) do
    Keyword.get(opts, :dataset) ||
      if Keyword.get(opts, :full, false), do: @default_full_dataset, else: @default_smoke_dataset
  end

  def normalize(opts) do
    requested = Keyword.get(opts, :profile, ProductProfile.default())

    with {:ok, normalized} <- ProductProfile.normalize(requested) do
      {:ok,
       opts
       |> apply_product_profile_defaults(normalized.requested)
       |> Keyword.put(:requested_profile, normalized.requested)
       |> Keyword.put(:profile, normalized.implementation)}
    end
  end

  defp apply_product_profile_defaults(opts, :balanced) do
    Keyword.put(opts, :model, :tner_roberta_large_ontonotes5)
  end

  defp apply_product_profile_defaults(opts, :openmed_pii) do
    Keyword.put(opts, :privacy_filter_model_id, "OpenMed/privacy-filter-nemotron-v2")
  end

  defp apply_product_profile_defaults(opts, _profile), do: opts

  def real_model_opt_in?(opts) do
    Keyword.get(opts, :real_model, false) or System.get_env("OBSCURA_EVAL_REAL_MODEL") == "1"
  end

  defp gliner_ortex_opt_in?(opts) do
    Keyword.get(opts, :gliner_ortex, false) or
      System.get_env("OBSCURA_GLINER_ORTEX") == "1" or
      System.get_env("OBSCURA_EVAL_GLINER_ORTEX") == "1"
  end

  defp gliner_native_opt_in?(opts) do
    Keyword.get(opts, :gliner_native, false) or
      System.get_env("OBSCURA_GLINER_NATIVE") == "1" or
      System.get_env("OBSCURA_EVAL_GLINER_NATIVE") == "1"
  end

  def gliner_profile_opted_in?(profile, opts) when profile in @gliner_native_profiles,
    do: gliner_native_opt_in?(opts)

  def gliner_profile_opted_in?(_profile, opts), do: gliner_ortex_opt_in?(opts)

  defp privacy_filter_opt_in?(opts) do
    Keyword.get(opts, :privacy_filter_native, false) or
      System.get_env("OBSCURA_EVAL_PRIVACY_FILTER_NATIVE") == "1" or
      not is_nil(privacy_filter_checkpoint(opts))
  end

  def privacy_filter_checkpoint(opts) do
    Keyword.get(opts, :privacy_filter_checkpoint) ||
      System.get_env("OBSCURA_PRIVACY_FILTER_CHECKPOINT")
  end

  def privacy_filter_model_id(opts) do
    Keyword.get(opts, :privacy_filter_model_id) ||
      System.get_env("OBSCURA_PRIVACY_FILTER_MODEL_ID") ||
      "openai/privacy-filter"
  end
end
