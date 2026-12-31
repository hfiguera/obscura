defmodule Obscura.Eval.PresidioCompatibility.ModelMetadata do
  @moduledoc false

  alias Obscura.Eval.PresidioCompatibility.GLiNEROptions
  alias Obscura.Eval.PresidioCompatibility.Profiles
  alias Obscura.PrivacyFilter.OpenMedPolicy
  alias Obscura.PrivacyFilter.Serving, as: PrivacyFilterServing
  alias Obscura.Recognizer.GLiNER.ModelRegistry, as: GLiNERModelRegistry
  alias Obscura.Recognizer.NER.Backend
  alias Obscura.Recognizer.NER.LocationGate
  alias Obscura.Recognizer.NER.ModelRegistry
  alias Obscura.Recognizer.NER.Routing

  require Profiles

  def maybe_put_model(report, profile, opts) when Profiles.is_real_ner(profile) do
    model_metadata = real_profile_model_metadata(profile, opts)

    report
    |> Map.put(:model, model_metadata)
    |> Map.put(:runtime_backend, Backend.metadata(opts))
  end

  def maybe_put_model(report, profile, opts) when Profiles.is_gliner_ortex(profile) do
    model = Keyword.get(opts, :gliner_model, :knowledgator_gliner_pii_base_v1)

    model_metadata =
      case GLiNERModelRegistry.metadata(model) do
        {:ok, metadata} -> metadata
        {:error, _reason} -> %{model_alias: model}
      end

    report
    |> Map.put(:model, model_metadata)
    |> Map.put(:runtime_backend, %{
      adapter: :ortex,
      execution_providers: Keyword.get(opts, :execution_providers, [:cpu]),
      opt_in_env: "OBSCURA_GLINER_ORTEX"
    })
    |> Map.put(:gliner, %{
      label_profile: GLiNEROptions.gliner_label_profile(profile, opts),
      onnx_variant:
        Keyword.get(
          opts,
          :onnx_variant,
          System.get_env("OBSCURA_GLINER_ONNX_VARIANT", "full")
        ),
      threshold: Keyword.get(opts, :gliner_threshold, 0.5),
      per_label_thresholds: GLiNEROptions.gliner_per_label_thresholds(profile, opts)
    })
  end

  def maybe_put_model(report, profile, opts) when Profiles.is_gliner_native(profile) do
    model = Keyword.get(opts, :gliner_model, :urchade_gliner_multi_pii_v1)
    serving = Keyword.get(opts, :runtime_serving)

    model_metadata =
      case GLiNERModelRegistry.metadata(model) do
        {:ok, metadata} -> metadata
        {:error, _reason} -> %{model_alias: model}
      end

    report
    |> Map.put(:model, model_metadata)
    |> Map.put(:runtime_backend, %{
      adapter: :native_nx_emily,
      device: :gpu,
      native: true,
      fallback: :raise,
      serving_metadata: if(serving, do: serving.metadata, else: %{}),
      opt_in_env: "OBSCURA_GLINER_NATIVE"
    })
    |> Map.put(:gliner, %{
      label_profile: GLiNEROptions.gliner_label_profile(profile, opts),
      threshold: Keyword.get(opts, :gliner_threshold, 0.5),
      per_label_thresholds: GLiNEROptions.gliner_per_label_thresholds(profile, opts)
    })
  end

  def maybe_put_model(report, profile, opts) when Profiles.is_privacy_filter(profile) do
    serving = Keyword.get(opts, :runtime_serving)

    report
    |> Map.put(:model, %{
      model_id: Profiles.privacy_filter_model_id(opts),
      architecture: "OpenAIPrivacyFilterForTokenClassification",
      checkpoint: Profiles.privacy_filter_checkpoint(opts),
      profile: profile,
      n_ctx: privacy_filter_report_n_ctx(opts),
      pad_windows: Keyword.get(opts, :privacy_filter_pad_windows, false),
      decoder: Keyword.get(opts, :privacy_filter_decoder, :viterbi),
      backend: Keyword.get(opts, :real_model_backend, :default),
      label_map_mode: Profiles.privacy_filter_label_map_mode(opts),
      min_span_logprob: Keyword.get(opts, :privacy_filter_min_span_logprob),
      optimization_policy: privacy_filter_optimization_policy(serving)
    })
    |> Map.put(:recognizer_execution, privacy_filter_recognizer_execution(profile))
    |> Map.put(:runtime_backend, %{
      adapter: :native_privacy_filter,
      serving_backend: privacy_filter_serving_backend(serving),
      serving_backend_metadata: privacy_filter_serving_backend_metadata(serving),
      opt_in_env: "OBSCURA_EVAL_PRIVACY_FILTER_NATIVE",
      checkpoint_env: "OBSCURA_PRIVACY_FILTER_CHECKPOINT",
      model_id_env: "OBSCURA_PRIVACY_FILTER_MODEL_ID"
    })
  end

  def maybe_put_model(report, _profile, _opts), do: report

  defp privacy_filter_recognizer_execution(:privacy_filter_native) do
    %{
      built_ins: false,
      recognizers: ["Obscura.Recognizer.PrivacyFilter.Native"],
      mode: :custom_recognizers_only
    }
  end

  defp privacy_filter_recognizer_execution(:hybrid_privacy_filter_native) do
    %{
      built_ins: true,
      recognizers: [":default", "Obscura.Recognizer.PrivacyFilter.Native"],
      mode: :built_ins_plus_privacy_filter_native
    }
  end

  defp privacy_filter_serving_backend(%PrivacyFilterServing{} = serving), do: serving.backend
  defp privacy_filter_serving_backend(_serving), do: nil

  defp privacy_filter_serving_backend_metadata(%PrivacyFilterServing{} = serving),
    do: serving.backend_metadata

  defp privacy_filter_serving_backend_metadata(_serving), do: %{}

  defp privacy_filter_optimization_policy(%PrivacyFilterServing{} = serving),
    do: OpenMedPolicy.metadata(serving)

  defp privacy_filter_optimization_policy(_serving), do: OpenMedPolicy.default_metadata()

  def maybe_put_secondary_gate(report, samples, :hybrid_ner_tner_jean_location_gated) do
    texts = Enum.map(samples, & &1.text)

    Map.put(report, :secondary_gate, LocationGate.summary(texts))
  end

  def maybe_put_secondary_gate(report, _samples, _profile), do: report

  defp real_profile_model_metadata(:hybrid_ner_tner_facebookai_org, _opts) do
    %{
      profile: :hybrid_ner_tner_facebookai_org,
      models: %{
        primary: model_metadata(:tner_roberta_large_ontonotes5),
        organization: model_metadata(:facebook_xlm_roberta_large_conll03_english)
      }
    }
  end

  defp real_profile_model_metadata(:hybrid_ner_tner_jean_location, opts) do
    entities = Profiles.requested_entities(:hybrid_ner_tner_jean_location, opts)
    serving_needs = Routing.tner_jean_serving_needs(entities)

    %{
      profile: :hybrid_ner_tner_jean_location,
      models: %{
        primary: model_metadata(:tner_roberta_large_ontonotes5),
        location: model_metadata(:jean_baptiste_roberta_large_ner_english)
      },
      execution: %{
        active_models: active_tner_jean_models(serving_needs),
        parallel_recognizers: Keyword.get(opts, :parallel_recognizers, false),
        requested_entities: entities,
        scoped_routing: Keyword.has_key?(opts, :entities)
      },
      policy: %{
        primary_entities: [:person, :organization],
        location_entities: [:location],
        location_thresholds: %{"LOC" => 0.995}
      }
    }
  end

  defp real_profile_model_metadata(:hybrid_ner_tner_jean_location_gated, opts) do
    entities = Profiles.requested_entities(:hybrid_ner_tner_jean_location_gated, opts)
    serving_needs = Routing.tner_jean_serving_needs(entities)

    %{
      profile: :hybrid_ner_tner_jean_location_gated,
      models: %{
        primary: model_metadata(:tner_roberta_large_ontonotes5),
        location: model_metadata(:jean_baptiste_roberta_large_ner_english)
      },
      execution: %{
        active_models: active_tner_jean_models(serving_needs),
        secondary_gate: :location_context,
        parallel_recognizers: Keyword.get(opts, :parallel_recognizers, false),
        requested_entities: entities,
        scoped_routing: Keyword.has_key?(opts, :entities)
      },
      policy: %{
        primary_entities: [:person, :organization],
        location_entities: [:location],
        location_thresholds: %{"LOC" => 0.995}
      }
    }
  end

  defp real_profile_model_metadata(:hybrid_ner_tner_jean_location_cascade, opts) do
    entities = Profiles.requested_entities(:hybrid_ner_tner_jean_location_cascade, opts)
    serving_needs = Routing.tner_jean_cascade_serving_needs(entities)

    %{
      profile: :hybrid_ner_tner_jean_location_cascade,
      models: %{
        primary: model_metadata(:tner_roberta_large_ontonotes5),
        location: model_metadata(:jean_baptiste_roberta_large_ner_english)
      },
      execution: %{
        active_models: active_tner_jean_models(serving_needs),
        secondary_gate: :primary_output,
        requested_entities: entities,
        scoped_routing: Keyword.has_key?(opts, :entities)
      },
      policy: %{
        primary_entities: [:person, :organization, :location],
        secondary_entities: [:location],
        trigger: Keyword.get(opts, :cascade_trigger, :missing),
        uncertainty_threshold: Keyword.get(opts, :cascade_uncertainty_threshold, 0.97),
        context_policy: Keyword.get(opts, :cascade_context_policy, :none),
        secondary_threshold: Keyword.get(opts, :cascade_secondary_threshold, 0.999)
      }
    }
  end

  defp real_profile_model_metadata(_profile, opts) do
    opts
    |> Keyword.get(:model, :dslim_bert_base_ner)
    |> model_metadata()
  end

  defp active_tner_jean_models(%{primary: primary?, location: location?}) do
    []
    |> maybe_add_active_model(primary?, :primary)
    |> maybe_add_active_model(location?, :location)
  end

  defp maybe_add_active_model(models, true, model), do: models ++ [model]
  defp maybe_add_active_model(models, false, _model), do: models

  defp model_metadata(model) do
    case ModelRegistry.metadata(model) do
      {:ok, metadata} -> metadata
      {:error, _reason} -> %{model_alias: model}
    end
  end

  defp privacy_filter_report_n_ctx(opts) do
    case Keyword.fetch(opts, :privacy_filter_n_ctx) do
      {:ok, n_ctx} -> n_ctx
      :error -> "auto"
    end
  end
end
