defmodule Obscura.Profile.Options do
  @moduledoc false

  alias Obscura.Diagnostic
  alias Obscura.Internal.AdapterOptions
  alias Obscura.Internal.Options

  @assets ~w(backend real_model_backend dependency_checker model_dir native_binary checkpoint
             privacy_filter_checkpoint config_path manifest_path onnx_path onnx_variant tokenizer_path
             weights_path)a
  @runtime @assets ++ ~w(serving servings primary_serving location_serving spacy_serving
                         gliner_serving privacy_filter_serving)a
  @controls ~w(allow_download offline timeout inactivity_timeout progress progress_interval
               stage_observer telemetry cache_probe runtime_owner entities recognizer_timeout
               score_threshold ner workers request_timeout emlx_queues)a
  @ner [:ner_serving_builder | AdapterOptions.keys(:ner_build) -- [:model]]
  @gliner ~w(gliner_serving_builder gliner_threshold gliner_per_label_thresholds gliner_flat_ner
             gliner_multi_label)a ++ (AdapterOptions.keys(:ortex) -- [:model, :label_profile])
  @openmed ~w(privacy_filter_serving_builder privacy_filter_label_map pad_windows decoder
              min_span_logprob sequence_length_buckets sequence_length_bucket_threshold logprob_conversion
              privacy_filter_decoder privacy_filter_min_span_logprob privacy_filter_sequence_length_buckets
              privacy_filter_sequence_length_bucket_threshold privacy_filter_logprob_conversion)a
  @prepare Enum.uniq(@assets ++ @controls ++ @ner ++ @gliner ++ @openmed)
  @preflight Enum.uniq([:prepare, :module_checker | @runtime ++ @prepare])

  @spec keys(atom()) :: [atom()]
  def keys(:prepare), do: @prepare
  def keys(:runtime), do: @runtime
  def keys(:preflight), do: @preflight

  @spec backend(atom(), keyword()) :: term()
  def backend(:openmed_pii, opts) do
    opts[:backend] || opts[:real_model_backend] ||
      System.get_env("OBSCURA_PRIVACY_FILTER_BACKEND") ||
      backend(:default, opts)
  end

  def backend(_, opts) do
    opts[:real_model_backend] || opts[:backend] || System.get_env("OBSCURA_REAL_MODEL_BACKEND") ||
      :default
  end

  @spec validate(term(), atom()) :: :ok | {:error, Diagnostic.t()}
  def validate(opts, scope) do
    with :ok <- Options.validate(opts, keys(scope)),
         :ok <- Options.booleans(opts, [:prepare, :offline, :allow_download, :telemetry]),
         :ok <- AdapterOptions.validate(Keyword.get(opts, :ner, []), :ner),
         :ok <- validate_callbacks(opts) do
      :ok
    else
      {:error, error} ->
        {:error,
         Diagnostic.new(:profile_requirements_unsatisfied,
           component: :profile_options,
           cause: error.code,
           metadata: %{
             option_validation: :failed,
             option: error.option,
             suggestion: error.suggestion
           }
         )}
    end
  end

  defp validate_callbacks(opts) do
    callbacks = ~w(dependency_checker module_checker ner_serving_builder
                   gliner_serving_builder privacy_filter_serving_builder)a

    case Enum.find(callbacks, &(Keyword.has_key?(opts, &1) and not is_function(opts[&1], 1))) do
      nil -> :ok
      key -> Options.invalid(key)
    end
  end
end
