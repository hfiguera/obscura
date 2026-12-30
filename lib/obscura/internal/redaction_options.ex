defmodule Obscura.Internal.RedactionOptions do
  @moduledoc false

  @analyzer_keys [
    :entities,
    :profile,
    :profile_runtime,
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
  @anonymizer_keys [
    :operators,
    :conflict_strategy,
    :merge_whitespace,
    :telemetry,
    :vault,
    :token_prefix,
    :token_suffix,
    :token_separator,
    :token_width,
    :token_case,
    :token_strategy
  ]

  @spec analyzer(keyword()) :: keyword()
  def analyzer(opts), do: Keyword.take(opts, @analyzer_keys)

  @spec anonymizer(keyword()) :: keyword()
  def anonymizer(opts), do: Keyword.take(opts, @anonymizer_keys)
end
