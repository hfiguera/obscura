defmodule Obscura.Eval.PresidioCompatibility.ServingBuilder do
  @moduledoc false

  alias Obscura.Eval.EntityMapping
  alias Obscura.Eval.PresidioCompatibility.GLiNEROptions
  alias Obscura.Eval.PresidioCompatibility.Profiles
  alias Obscura.Internal.AdapterOptions
  alias Obscura.PrivacyFilter.LabelMap, as: PrivacyFilterLabelMap
  alias Obscura.PrivacyFilter.OpenMedPolicy
  alias Obscura.PrivacyFilter.Serving, as: PrivacyFilterServing
  alias Obscura.Recognizer.GLiNER.Native, as: GLiNERNative
  alias Obscura.Recognizer.GLiNER.Ortex, as: GLiNEROrtex
  alias Obscura.Recognizer.NER.Routing
  alias Obscura.Recognizer.NER.Serving

  require Profiles

  def build(:hybrid_ner_tner_facebookai_org, opts) do
    with {:ok, primary} <-
           opts
           |> Keyword.put(:model, :tner_roberta_large_ontonotes5)
           |> Keyword.put_new(:compile, batch_size: 1, sequence_length: 128)
           |> AdapterOptions.take(:ner_build)
           |> Serving.build(),
         {:ok, organization} <-
           opts
           |> Keyword.put(:model, :facebook_xlm_roberta_large_conll03_english)
           |> Keyword.put_new(:compile, batch_size: 1, sequence_length: 128)
           |> AdapterOptions.take(:ner_build)
           |> Serving.build() do
      {:ok, %{primary: primary, organization: organization}}
    end
  end

  def build(profile, opts)
      when profile in [
             :hybrid_ner_tner_jean_location,
             :hybrid_ner_tner_jean_location_gated,
             :hybrid_ner_tner_jean_location_cascade
           ] do
    needs =
      profile
      |> Profiles.requested_entities(opts)
      |> tner_jean_serving_needs(profile)

    with {:ok, primary} <- maybe_build_tner_primary_serving(needs.primary, opts),
         {:ok, location} <- maybe_build_jean_location_serving(needs.location, opts) do
      {:ok, %{primary: primary, location: location}}
    end
  end

  def build(profile, opts) when Profiles.is_real_ner(profile) do
    opts
    |> Keyword.put_new(:compile, batch_size: 1, sequence_length: 128)
    |> AdapterOptions.take(:ner_build)
    |> Serving.build()
  end

  def build(profile, opts) when Profiles.is_gliner_ortex(profile) do
    opts
    |> GLiNEROptions.gliner_serving_opts(profile)
    |> AdapterOptions.take(:ortex)
    |> GLiNEROrtex.build()
  end

  def build(profile, opts) when Profiles.is_gliner_native(profile) do
    opts
    |> GLiNEROptions.gliner_serving_opts(profile)
    |> AdapterOptions.take(:native)
    |> GLiNERNative.build()
  end

  def build(profile, opts) when Profiles.is_privacy_filter(profile) do
    opts
    |> privacy_filter_serving_opts()
    |> PrivacyFilterServing.build()
  end

  def build(_profile, _opts), do: {:ok, nil}

  defp maybe_build_tner_primary_serving(false, _opts), do: {:ok, nil}

  defp maybe_build_tner_primary_serving(true, opts) do
    opts
    |> Keyword.put(:model, :tner_roberta_large_ontonotes5)
    |> Keyword.put_new(:compile, batch_size: 1, sequence_length: 128)
    |> AdapterOptions.take(:ner_build)
    |> Serving.build()
  end

  defp tner_jean_serving_needs(entities, :hybrid_ner_tner_jean_location_cascade),
    do: Routing.tner_jean_cascade_serving_needs(entities)

  defp tner_jean_serving_needs(entities, _profile),
    do: Routing.tner_jean_serving_needs(entities)

  defp maybe_build_jean_location_serving(false, _opts), do: {:ok, nil}

  defp maybe_build_jean_location_serving(true, opts) do
    opts
    |> Keyword.put(:model, :jean_baptiste_roberta_large_ner_english)
    |> Keyword.put_new(:compile, batch_size: 1, sequence_length: 128)
    |> AdapterOptions.take(:ner_build)
    |> Serving.build()
  end

  defp privacy_filter_serving_opts(opts) do
    [
      checkpoint: Profiles.privacy_filter_checkpoint(opts),
      pad_windows: Keyword.get(opts, :privacy_filter_pad_windows, false),
      trim_span_whitespace: true,
      discard_overlapping_spans: true
    ]
    |> Keyword.merge(OpenMedPolicy.effective_options(opts))
    |> maybe_put_privacy_filter_n_ctx(opts)
    |> maybe_put_privacy_filter_backend(opts)
    |> maybe_put_privacy_filter_label_map(opts)
    |> maybe_put_privacy_filter_min_span_logprob(opts)
  end

  def maybe_put_privacy_filter_dataset_policy(opts, loaded, profile)
      when Profiles.is_privacy_filter(profile) do
    label_map_mode = Profiles.privacy_filter_label_map_mode(opts)
    opts = Keyword.put(opts, :privacy_filter_label_map_mode, label_map_mode)

    case label_map_mode do
      :presidio_research ->
        Keyword.put(opts, :privacy_filter_label_map, PrivacyFilterLabelMap.presidio_research())

      :supported ->
        supported_entities = mapped_supported_entities(loaded)

        Keyword.put(
          opts,
          :privacy_filter_label_map,
          PrivacyFilterLabelMap.for_entities(
            supported_entities,
            PrivacyFilterLabelMap.presidio_research()
          )
        )

      _default ->
        opts
    end
  end

  def maybe_put_privacy_filter_dataset_policy(opts, _loaded, _profile), do: opts

  defp mapped_supported_entities(loaded) do
    loaded
    |> Map.get(:supported_entity_counts, %{})
    |> Map.keys()
    |> Enum.flat_map(&mapped_entity/1)
    |> Enum.uniq()
  end

  defp mapped_entity(source_entity) do
    case EntityMapping.to_obscura(source_entity) do
      {:ok, entity} -> [entity]
      {:error, _reason} -> []
    end
  end

  defp maybe_put_privacy_filter_n_ctx(serving_opts, opts) do
    case Keyword.fetch(opts, :privacy_filter_n_ctx) do
      {:ok, n_ctx} -> Keyword.put(serving_opts, :n_ctx, n_ctx)
      :error -> serving_opts
    end
  end

  defp maybe_put_privacy_filter_backend(serving_opts, opts) do
    case Keyword.fetch(opts, :real_model_backend) do
      {:ok, backend} -> Keyword.put(serving_opts, :backend, backend)
      :error -> serving_opts
    end
  end

  defp maybe_put_privacy_filter_label_map(serving_opts, opts) do
    case Keyword.fetch(opts, :privacy_filter_label_map) do
      {:ok, label_map} -> Keyword.put(serving_opts, :label_map, label_map)
      :error -> serving_opts
    end
  end

  defp maybe_put_privacy_filter_min_span_logprob(serving_opts, opts) do
    case Keyword.fetch(opts, :privacy_filter_min_span_logprob) do
      {:ok, min_span_logprob} -> Keyword.put(serving_opts, :min_span_logprob, min_span_logprob)
      :error -> serving_opts
    end
  end
end
