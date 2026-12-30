defmodule Obscura do
  @moduledoc """
  Detects and redacts personal information locally.

  Use `redact/2` for a one-step replacement. Read `result.text` for a
  string and `result.data` for a map or list.

      iex> {:ok, result} = Obscura.redact("Send to jane@example.com")
      iex> result.text
      "Send to [EMAIL]"

  ## Pick a workflow

  * Inspect matches with `analyze/2` or `analyze_many/2`.
  * Apply different replacements to existing detections with `anonymize/3`.
  * Restore tokens created with a vault using `rehydrate/2`.

  The default rules cover common identifiers. Use `profile: :fast` for
  additional context rules. For names and places in prose,
  [choose a profile](profiles.md) and prepare its runtime once.

  All five functions return `{:ok, value}` or `{:error, reason}`. On error,
  stop before sending the original to a log or external service. Even a
  successful result can contain missed values. Review the
  [known limitations](known-limitations.md).
  """

  alias Obscura.Analyzer
  alias Obscura.Anonymizer
  alias Obscura.Rehydrator
  alias Obscura.Structured

  @doc """
  Finds matches in a UTF-8 string without changing it.

  Returns a list of `Obscura.Analyzer.Result` structs. An empty list means
  no matches. Each range starts at `start` and ends just before `end`, in
  bytes relative to the input.

      iex> {:ok, [match]} = Obscura.analyze("Zoë: jane@example.com", include_text: false)
      iex> {match.entity, match.start, match.end, match.text}
      {:email, 6, 22, nil}

  ## Common options

  * `:entities` limits detection to the listed types. By default all
    entities supported by the selected profile are eligible.
  * `:profile` accepts a profile name or prepared runtime. The default
    is `:regex_only`. See [supported entities](profiles.md#supported-entities).
  * `:include_text` defaults to `true`. Set it to `false` to omit matched
    text from built-in results. Metadata can still contain personal data.
  * `:score_threshold` filters out lower scores. The default is `0.0`.
    A negative threshold returns `{:error, :invalid_score_threshold}`.

  See the [option reference](public-api-stability.md#analyze) for advanced settings.
  """
  @spec analyze(String.t(), keyword()) :: {:ok, [Obscura.Analyzer.Result.t()]} | {:error, term()}
  def analyze(text, opts \\ [])

  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    Analyzer.analyze(text, opts)
  end

  def analyze(_text, _opts), do: {:error, :invalid_analyze_arguments}

  @doc """
  Analyzes a list of strings and returns one list of matches per input, in order.

  Accepts the options of `analyze/2`. Set `:batch_size` (default `8`) to
  control batching. Each match uses offsets within its own string.
  A failed batch returns an error tuple.

      iex> texts = ["Hello", "Email jane@example.com"]
      iex> {:ok, [[], [match]]} = Obscura.analyze_many(texts, entities: [:email])
      iex> match.entity
      :email
  """
  @spec analyze_many([String.t()], keyword()) ::
          {:ok, [[Obscura.Analyzer.Result.t()]]} | {:error, term()}
  def analyze_many(texts, opts \\ [])

  def analyze_many(texts, opts) when is_list(texts) and is_list(opts) do
    Analyzer.analyze_many(texts, opts)
  end

  def analyze_many(_texts, _opts), do: {:error, :invalid_analyze_many_arguments}

  @doc """
  Applies replacements to a string using detections you already have.

  Pass the original text and the complete results from `analyze/2`.
  Filtering results or rebuilding them as maps can lose extra ranges
  that require irreversible replacement.

      iex> text = "Contact jane@example.com"
      iex> {:ok, matches} = Obscura.analyze(text)
      iex> operators = %{email: %{type: :replace, value: "[PRIVATE]"}}
      iex> {:ok, result} = Obscura.anonymize(text, matches, operators: operators)
      iex> result.text
      "Contact [PRIVATE]"

  Common identifiers use labels such as `[EMAIL]`. Other matches use
  `[REDACTED]` unless you supply a replacement.
  Invalid [operator configurations](operators.md) return
  `{:error, %Obscura.Anonymizer.Error{}}`.
  """
  @spec anonymize(String.t(), [map() | struct()], keyword()) ::
          {:ok, Obscura.Anonymizer.Result.t()} | {:error, term()}
  def anonymize(text, analyzer_results, opts \\ [])

  def anonymize(text, analyzer_results, opts)
      when is_binary(text) and is_list(analyzer_results) and is_list(opts) do
    Anonymizer.anonymize(text, analyzer_results, opts)
  end

  def anonymize(_text, _analyzer_results, _opts), do: {:error, :invalid_anonymize_arguments}

  @doc """
  Detects and replaces sensitive values in text or structured data.

  Accepts the detection options of `analyze/2` and the replacement options
  of `anonymize/3`. By default, each match gets a label such as `[EMAIL]`
  or the fallback `[REDACTED]`.

      iex> input = %{user: "jane@example.com", secret: "private"}
      iex> {:ok, result} = Obscura.redact(input, field_policies: %{secret: :drop})
      iex> result.data
      %{user: "[EMAIL]"}

  Strings return `Obscura.Anonymizer.Result`. Maps, lists and opted-in
  structs return `Obscura.Structured.Result`. Use `:field_policies` to
  drop or replace a field regardless of its contents. Tuples pass through
  unchanged. See [structured redaction](structured-redaction.md).

  Handle errors before using the output. For example, a configured
  operator can fail validation even when the input is valid.
  """
  @spec redact(term(), keyword()) ::
          {:ok, Anonymizer.Result.t() | Structured.Result.t()} | {:error, term()}
  def redact(input, opts \\ [])

  def redact(input, opts) when is_binary(input) and is_list(opts) do
    analyze_opts =
      Keyword.take(opts, [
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
      ])

    anonymize_opts =
      Keyword.drop(opts, [
        :entities,
        :profile,
        :profile_runtime,
        :language,
        :score_threshold,
        :explain,
        :include_text,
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
        :nlp_engine_opts
      ])

    Anonymizer.Engine.redact(input, analyze_opts, anonymize_opts)
  end

  def redact(input, opts) when is_list(opts) do
    Structured.redact(input, opts)
  end

  def redact(_input, _opts), do: {:error, :invalid_redact_arguments}

  @doc """
  Restores tokens in strings or structured values using the original vault.

  Pass the session's `:vault`. Without one the call returns
  `{:error, :missing_vault}`. Unknown tokens remain unchanged unless you
  set `unknown: :error`.

      iex> {:ok, vault} = Obscura.Vault.Memory.start_link()
      iex> operators = %{email: %{type: :pseudonymize}}
      iex> {:ok, result} = Obscura.redact("jane@example.com", operators: operators, vault: vault)
      iex> Obscura.rehydrate(result.text, vault: vault)
      {:ok, "jane@example.com"}
      iex> GenServer.stop(vault)
      :ok

  Restore values only for authorized recipients. See
  [vault isolation](vaults.md#session-isolation) for lifetime and access rules.
  """
  @spec rehydrate(term(), keyword()) :: {:ok, term()} | {:error, term()}
  def rehydrate(input, opts \\ [])

  def rehydrate(input, opts) when is_binary(input) and is_list(opts) do
    Rehydrator.rehydrate(input, opts)
  end

  def rehydrate(input, opts) when is_list(opts) do
    Obscura.Rehydrator.Structured.rehydrate(input, opts)
  end

  def rehydrate(_input, _opts), do: {:error, :invalid_rehydrate_arguments}
end
