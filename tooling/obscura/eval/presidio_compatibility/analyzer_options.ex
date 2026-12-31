defmodule Obscura.Eval.PresidioCompatibility.AnalyzerOptions do
  @moduledoc false

  alias Obscura.Eval.ModelOutputs
  alias Obscura.Eval.PresidioCompatibility.GLiNEROptions
  alias Obscura.Eval.PresidioCompatibility.NEROptions
  alias Obscura.Eval.PresidioCompatibility.Profiles
  alias Obscura.Eval.Profile
  alias Obscura.NLP.Engine.Bumblebee, as: BumblebeeEngine
  alias Obscura.Recognizer.GLiNER
  alias Obscura.Recognizer.NER
  alias Obscura.Recognizer.NER.FakeServing
  alias Obscura.Recognizer.NER.Routing
  alias Obscura.Recognizer.NER.Secondary, as: SecondaryNER
  alias Obscura.Recognizer.PrivacyFilter.Native, as: PrivacyFilterNative

  def build(_sample, :real_ner, serving, opts) do
    [
      profile: :real_ner,
      entities: Profiles.requested_entities(:real_ner, opts),
      recognizers: [{NER, NEROptions.real_ner_opts(serving, opts)}],
      nlp_engine: {BumblebeeEngine, serving: serving},
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 60_000),
      include_text: false
    ]
  end

  def build(_sample, profile, serving, opts)
      when profile in [
             :hybrid_ner,
             :hybrid_ner_conservative,
             :hybrid_ner_balanced,
             :hybrid_ner_org,
             :hybrid_ner_org_high_recall,
             :hybrid_ner_dbmdz_conservative,
             :hybrid_ner_tner_conservative,
             :hybrid_ner_tner_high_recall,
             :hybrid_ner_bigmed_conservative
           ] do
    [
      profile: profile,
      entities: Profiles.requested_entities(profile, opts),
      recognizers: [
        :default,
        {NER, NEROptions.hybrid_ner_opts(profile, serving, opts)}
      ],
      nlp_engine: {BumblebeeEngine, serving: serving},
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 60_000),
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(_sample, :hybrid_ner_tner_facebookai_org, serving, opts) do
    [
      profile: :hybrid_ner_tner_facebookai_org,
      entities: Profiles.requested_entities(:hybrid_ner_tner_facebookai_org, opts),
      recognizers: [
        :default,
        {NER, NEROptions.tner_primary_opts(serving.primary, opts)},
        {SecondaryNER, NEROptions.facebookai_organization_opts(serving.organization, opts)}
      ],
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 120_000),
      parallel_recognizers: Keyword.get(opts, :parallel_recognizers, false),
      conflict_strategy: Keyword.get(opts, :conflict_strategy, :default),
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(_sample, :hybrid_ner_tner_jean_location, serving, opts) do
    entities = Profiles.requested_entities(:hybrid_ner_tner_jean_location, opts)

    [
      profile: :hybrid_ner_tner_jean_location,
      entities: entities,
      recognizers:
        Routing.tner_jean_recognizers(
          entities,
          NEROptions.maybe_tner_person_organization_opts(serving, opts),
          NEROptions.maybe_jean_baptiste_location_opts(serving, opts)
        ),
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 120_000),
      conflict_strategy: Keyword.get(opts, :conflict_strategy, :default),
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(_sample, :hybrid_ner_tner_jean_location_gated, serving, opts) do
    entities = Profiles.requested_entities(:hybrid_ner_tner_jean_location_gated, opts)

    [
      profile: :hybrid_ner_tner_jean_location_gated,
      entities: entities,
      recognizers:
        Routing.tner_jean_recognizers(
          entities,
          NEROptions.maybe_tner_person_organization_opts(serving, opts),
          NEROptions.maybe_gated_jean_baptiste_location_opts(serving, opts)
        ),
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 120_000),
      conflict_strategy: Keyword.get(opts, :conflict_strategy, :default),
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(_sample, :hybrid_ner_tner_jean_location_cascade, serving, opts) do
    opts = Keyword.put_new(opts, :cascade_secondary_threshold, 0.999)
    entities = Profiles.requested_entities(:hybrid_ner_tner_jean_location_cascade, opts)

    [
      profile: :hybrid_ner_tner_jean_location_cascade,
      entities: entities,
      recognizers:
        Routing.tner_jean_cascade_recognizers(
          entities,
          NEROptions.maybe_tner_cascade_primary_opts(serving, opts),
          NEROptions.maybe_jean_baptiste_location_opts(serving, opts),
          NEROptions.cascade_opts(opts)
        ),
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 120_000),
      conflict_strategy: Keyword.get(opts, :conflict_strategy, :default),
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(sample, :nlp, _serving, _opts) do
    [
      profile: :nlp,
      entities: Profile.supported_entities(:nlp),
      recognizers: [
        :default,
        {NER, serving: FakeServing.new(%{sample.text => ModelOutputs.from_sample(sample)})}
      ]
    ]
  end

  def build(_sample, :gliner_ortex, serving, opts) do
    [
      profile: :gliner_ortex,
      entities: Profiles.requested_entities(:gliner_ortex, opts),
      built_ins: false,
      recognizers: [{GLiNER, GLiNEROptions.gliner_opts(serving, opts)}],
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 120_000),
      include_text: false,
      conflict_strategy: :none
    ]
  end

  def build(_sample, :hybrid_gliner_ortex, serving, opts) do
    [
      profile: :hybrid_gliner_ortex,
      entities: Profiles.requested_entities(:hybrid_gliner_ortex, opts),
      recognizers: [
        :default,
        {GLiNER, GLiNEROptions.hybrid_gliner_opts(serving, opts)}
      ],
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 120_000),
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(_sample, :hybrid_gliner_urchade, serving, opts) do
    opts =
      opts
      |> Keyword.put_new(:gliner_model, :urchade_gliner_multi_pii_v1)
      |> Keyword.put_new(:gliner_label_profile, :open_class)
      |> Keyword.put_new(:gliner_per_label_thresholds, GLiNEROptions.urchade_thresholds())

    [
      profile: :hybrid_gliner_urchade,
      entities: Profiles.requested_entities(:hybrid_gliner_urchade, opts),
      recognizers: [
        :default,
        {GLiNER, GLiNEROptions.hybrid_gliner_opts(serving, opts)}
      ],
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 120_000),
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(_sample, :hybrid_gliner_urchade_native, serving, opts) do
    opts =
      opts
      |> Keyword.put_new(:gliner_model, :urchade_gliner_multi_pii_v1)
      |> Keyword.put_new(:gliner_label_profile, :open_class)
      |> Keyword.put_new(:gliner_per_label_thresholds, GLiNEROptions.urchade_thresholds())

    [
      profile: :hybrid_gliner_urchade_native,
      entities: Profiles.requested_entities(:hybrid_gliner_urchade_native, opts),
      recognizers: [
        :default,
        {GLiNER, GLiNEROptions.hybrid_gliner_opts(serving, opts)}
      ],
      recognizer_timeout: Keyword.get(opts, :recognizer_timeout, 120_000),
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(_sample, :privacy_filter_native, serving, opts) do
    [
      profile: :privacy_filter_native,
      entities: Profiles.requested_entities(:privacy_filter_native, opts),
      built_ins: false,
      recognizers: [{PrivacyFilterNative, privacy_filter_recognizer_opts(serving, opts)}],
      recognizer_timeout: 300_000,
      include_text: false,
      conflict_strategy: :none
    ]
  end

  def build(_sample, :hybrid_privacy_filter_native, serving, opts) do
    [
      profile: :hybrid_privacy_filter_native,
      entities: Profiles.requested_entities(:hybrid_privacy_filter_native, opts),
      recognizers: [
        :default,
        {PrivacyFilterNative, privacy_filter_recognizer_opts(serving, opts)}
      ],
      recognizer_timeout: 300_000,
      include_text: false
    ]
    |> Keyword.merge(phone_opts(opts))
  end

  def build(_sample, profile, _serving, opts) do
    [profile: profile, entities: Profiles.requested_entities(profile, opts)]
    |> Keyword.merge(phone_opts(opts))
  end

  defp privacy_filter_recognizer_opts(serving, opts) do
    [
      serving: serving,
      timing_ref: Keyword.get(opts, :privacy_filter_timing_ref),
      timing_recipient: Keyword.get(opts, :privacy_filter_timing_recipient)
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp phone_opts(opts) do
    []
    |> maybe_put_phone_opt(opts, :phone_parser)
    |> maybe_put_phone_opt(opts, :phone_validator)
    |> maybe_put_phone_opt(opts, :phone_regions)
  end

  defp maybe_put_phone_opt(acc, opts, key) do
    case Keyword.fetch(opts, key) do
      {:ok, value} -> Keyword.put(acc, key, value)
      :error -> acc
    end
  end
end
