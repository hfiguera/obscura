defmodule Obscura.Internal.AdapterOptions do
  @moduledoc false

  alias Obscura.Internal.Options
  alias Obscura.Internal.RedactionOptions

  # Recognizer and NLP callbacks also receive the normalized analyzer context.
  @context [:requested_profile | RedactionOptions.keys(:analyze)]
  @ner ~w(aggregation aggregation_strategy alignment_mode boundary_normalization
          context_required_below_labels context_required_below_thresholds context_required_labels
          context_words_by_entity context_words_by_label label_map labels_to_ignore
          low_confidence_score_multiplier low_score_entity_names low_score_labels
          model_chunk_overlap model_chunk_size model_chunking model_postprocessors
          negative_context_reject_labels negative_context_words_by_label offset_unit
          per_entity_thresholds per_label_thresholds strict_phrase_validation stride unknown_labels
          validate_structured_model_entities weak_context_words_by_label)a
  @backend ~w(backend real_model_backend device
              dependency_checker application_starter nx_backend_setter
              nx_defn_options_setter stage_observer)a
  @ner_build @backend ++ ~w(model id required? model_id tokenizer tokenizer_id aggregation
               label_map offset_unit policy backend_inspector compile defn_options
               preallocate_params offline model_load_opts tokenizer_load_opts model_repository_opts
               tokenizer_repository_opts asset_load_retries asset_load_retry_delay bumblebee_module
               bumblebee_text_module telemetry)a
  @gliner ~w(model label_profile threshold per_label_thresholds flat_ner multi_label max_width
             max_length class_token_index embed_ent_token)a
  @ortex @gliner ++
           ~w(dependency_checker model_dir config_path tokenizer_path onnx_path
                       execution_providers optimization_level ortex_module)a
  @filter ~w(score min_span_logprob label_map)a
  @filter_build @backend ++
                  ~w(checkpoint config decoder discard_overlapping_spans dtypes
                  exla_device label_info label_map layout logprob_conversion min_span_logprob
                  model_fun n_ctx pad_windows params sequence_length_bucket_threshold
                  sequence_length_buckets trim_span_whitespace viterbi_biases viterbi_calibration_path)a
  @spacy ~w(name backend real_model_backend model_dir native_binary runtime_owner workers request_timeout)a

  @spec keys(atom()) :: [atom()]
  def keys(:context), do: @context
  def keys(:ner), do: @ner ++ @context
  def keys(:ner_build), do: @ner_build
  def keys(:bumblebee), do: [:build_serving, :strict_phrase_validation | @ner_build ++ @context]
  def keys(:spacy), do: @spacy
  def keys(:spacy_recognizer), do: [:boundary_policy | @context]
  def keys(:phone), do: [:phone_parser_filter | @context]
  def keys(:gliner), do: @gliner
  def keys(:gliner_recognizer), do: [:adapter | @context ++ @ortex]
  def keys(:ortex), do: @ortex
  def keys(:filter), do: @filter
  def keys(:filter_build), do: @filter_build

  def keys(:filter_recognizer),
    do: [:timing_recipient, :timing_ref | @context ++ @filter ++ @filter_build]

  @spec validate(term(), atom()) :: Options.result()
  def validate([], _scope), do: :ok
  def validate(opts, scope), do: Options.validate(opts, keys(scope))

  @spec ortex_providers(keyword()) :: {:ok, [atom()]} | {:error, Obscura.ConfigurationError.t()}
  def ortex_providers(opts) do
    providers = Keyword.get(opts, :execution_providers, [:cpu])

    # Upstream silently maps unknown provider names to CPU.
    if is_list(providers) and providers != [] and
         Enum.all?(providers, &(&1 in ~w(cpu cuda tensorrt acl dnnl onednn directml rocm)a)) do
      {:ok,
       Enum.map(providers, fn
         :dnnl -> :onednn
         provider -> provider
       end)}
    else
      Options.invalid(:execution_providers)
    end
  end

  @spec take(keyword(), atom()) :: keyword()
  def take(opts, scope), do: Keyword.take(opts, keys(scope))
end
