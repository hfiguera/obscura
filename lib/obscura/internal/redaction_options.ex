defmodule Obscura.Internal.RedactionOptions do
  @moduledoc false

  alias Obscura.Internal.Options
  alias Obscura.Vault.Token

  @analyzer_keys [
    :entities,
    :profile,
    :language,
    :score_threshold,
    :explain,
    :include_text,
    :conflict_strategy,
    :recognizers,
    :built_ins,
    :deny_lists,
    :allow_list,
    :context,
    :context_window,
    :context_prefix_count,
    :context_suffix_count,
    :context_boost,
    :context_min_score,
    :context_match,
    :context_policies,
    :detect_language,
    :language_detector,
    :ner,
    :serving,
    :servings,
    :primary_serving,
    :location_serving,
    :privacy_filter_serving,
    :gliner_serving,
    :gliner_threshold,
    :gliner_per_label_thresholds,
    :gliner_flat_ner,
    :gliner_multi_label,
    :spacy_serving,
    :request_timeout,
    :batch_size,
    :recognizer_timeout,
    :parallel_recognizers,
    :phone_parser,
    :phone_validator,
    :phone_regions,
    :nlp_artifacts,
    :nlp_engine,
    :nlp_engine_opts,
    :telemetry
  ]
  @token_keys Keyword.keys(Token.default_options())
  @anonymizer_keys ~w(operators conflict_strategy merge_whitespace telemetry vault)a ++
                     @token_keys
  @text_keys Enum.uniq(@analyzer_keys ++ @anonymizer_keys)
  @structured_keys ~w(field_policies traverse_structs preserve_structs max_depth dry_run)a ++
                     @text_keys
  @rehydration_keys [:unknown, :telemetry] ++ @token_keys

  @spec keys(atom()) :: [atom()]
  def keys(:analyze), do: @analyzer_keys
  def keys(:anonymize), do: @anonymizer_keys
  def keys(:text), do: @text_keys
  def keys(:structured), do: @structured_keys
  def keys(:protocol), do: [:path, :redact_credentials | @structured_keys]
  def keys(:llm), do: [:roles, :create_vault | @text_keys]
  def keys(:rehydrate), do: [:vault | @rehydration_keys]
  def keys(:vault_rehydrate), do: @rehydration_keys
  def keys(:structured_rehydrate), do: [:traverse_structs, :preserve_structs | keys(:rehydrate)]

  @spec validate(term(), atom()) :: Options.result()
  def validate(opts, scope) do
    with :ok <- Options.validate(opts, keys(scope)) do
      Options.booleans(opts, [:telemetry])
    end
  end

  @spec analyzer(keyword()) :: keyword()
  def analyzer(opts), do: Keyword.take(opts, @analyzer_keys)

  @spec anonymizer(keyword()) :: keyword()
  def anonymizer(opts), do: Keyword.take(opts, @anonymizer_keys)
end
