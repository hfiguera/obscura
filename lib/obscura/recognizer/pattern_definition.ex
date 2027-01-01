defmodule Obscura.Recognizer.PatternDefinition do
  @moduledoc """
  Data-backed custom pattern recognizer definition.
  """

  alias Obscura.Analyzer.Explanation
  alias Obscura.Analyzer.Result
  alias Obscura.Context.Label
  alias Obscura.Internal.Offset
  alias Obscura.Internal.Options
  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.PatternCapture

  @enforce_keys [:name, :entity, :patterns]
  defstruct [
    :name,
    :entity,
    :patterns,
    :validate,
    :invalidate,
    :context_policy,
    context: [],
    metadata: %{}
  ]

  @type pattern :: %{
          required(:name) => atom(),
          required(:regex) => Regex.t(),
          required(:score) => float(),
          optional(:capture) => String.t() | pos_integer()
        }
  @typedoc "Compiled label requirement built by `new!/1`."
  @opaque context_policy :: Label.t()

  @type t :: %__MODULE__{
          name: atom(),
          entity: atom(),
          patterns: [pattern()],
          validate: (String.t() -> term()) | nil,
          invalidate: (String.t() -> term()) | nil,
          context: [String.t()],
          context_policy: context_policy() | nil,
          metadata: map()
        }

  @doc """
  Builds a pattern definition or raises for invalid input.

  Set `:capture` on a pattern to a group name or a positive, one-based
  index to return only its value. By default the entire match is used.
  See [selecting a capture group](recognizers.md#selecting-a-capture-group).

  Set `context_policy: [require_label: true]` to accept only values immediately
  following a literal alias from `:context` on the same line. The separator
  can use up to `:max_gap` bytes (default 16). This check precedes validation.
  See [requiring a label](recognizers.md#requiring-a-label).
  """
  @spec new!(keyword()) :: t()
  def new!(opts) do
    Options.validate!(opts, [
      :name,
      :entity,
      :patterns,
      :validate,
      :invalidate,
      :context,
      :context_policy,
      :metadata
    ])

    for key <- @enforce_keys, not Keyword.has_key?(opts, key) do
      raise ArgumentError, "missing pattern option #{inspect(key)}"
    end

    definition = %__MODULE__{
      name: Keyword.fetch!(opts, :name),
      entity: Keyword.fetch!(opts, :entity),
      patterns: Keyword.fetch!(opts, :patterns),
      validate: Keyword.get(opts, :validate),
      invalidate: Keyword.get(opts, :invalidate),
      context: List.wrap(Keyword.get(opts, :context, [])),
      metadata: Keyword.get(opts, :metadata, %{})
    }

    case validate_definition(definition) do
      :ok ->
        case Keyword.fetch(opts, :context_policy) do
          :error ->
            definition

          {:ok, policy} ->
            %{
              definition
              | context_policy: Label.new!(definition.context, policy),
                patterns: Enum.map(definition.patterns, &Label.anchor/1)
            }
        end

      {:error, reason} ->
        raise ArgumentError, "invalid pattern definition: #{inspect(reason)}"
    end
  end

  @doc false
  @spec analyze(t(), String.t(), keyword()) ::
          [Result.t()] | {:error, :invalid_callback_result | :invalid_capture}
  def analyze(%__MODULE__{} = definition, text, opts) when is_binary(text) do
    labels = Label.index(definition.context_policy, text)

    definition.patterns
    |> Enum.reduce_while({:ok, []}, fn pattern, {:ok, acc} ->
      case scan_pattern(definition, pattern, text, opts, labels) do
        {:ok, results} -> {:cont, {:ok, [results | acc]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, results} -> results |> Enum.reverse() |> List.flatten()
      {:error, _reason} = error -> error
    end
  end

  @doc false
  @spec supported_entities(t()) :: [atom()]
  def supported_entities(%__MODULE__{entity: entity}), do: [entity]

  defp validate_definition(%__MODULE__{} = definition) do
    with :ok <- validate_identity(definition),
         :ok <- validate_patterns(definition),
         :ok <- validate_context_and_metadata(definition) do
      validate_callbacks(definition)
    end
  end

  defp validate_identity(definition) do
    cond do
      not is_atom(definition.name) -> {:error, :invalid_name}
      not is_atom(definition.entity) -> {:error, :invalid_entity}
      true -> :ok
    end
  end

  defp validate_patterns(definition) do
    cond do
      not is_list(definition.patterns) -> {:error, :invalid_patterns}
      not Enum.all?(definition.patterns, &valid_pattern?/1) -> {:error, :invalid_pattern}
      not Enum.all?(definition.patterns, &PatternCapture.valid?/1) -> {:error, :invalid_capture}
      true -> :ok
    end
  end

  defp validate_context_and_metadata(definition) do
    cond do
      not is_list(definition.context) -> {:error, :invalid_context}
      not Enum.all?(definition.context, &is_binary/1) -> {:error, :invalid_context}
      not is_map(definition.metadata) -> {:error, :invalid_metadata}
      true -> :ok
    end
  end

  defp validate_callbacks(definition) do
    cond do
      not valid_callback?(definition.validate) -> {:error, :invalid_validate}
      not valid_callback?(definition.invalidate) -> {:error, :invalid_invalidate}
      true -> :ok
    end
  end

  defp valid_callback?(nil), do: true
  defp valid_callback?(callback), do: is_function(callback, 1)

  defp valid_pattern?(%{name: name, regex: %Regex{}, score: score})
       when is_atom(name) and is_number(score),
       do: true

  defp valid_pattern?(_pattern), do: false

  defp scan_pattern(definition, pattern, text, opts, labels) do
    pattern
    |> PatternCapture.matches(text, labels)
    |> Enum.reduce_while({:ok, []}, fn
      {:invalid_capture, _label}, _acc ->
        {:halt, {:error, :invalid_capture}}

      {{start, match_length}, label}, {:ok, acc} ->
        value = binary_part(text, start, match_length)

        case validate_match(definition, pattern, value, label) do
          {:ok, score, validation, metadata} ->
            result =
              result(%{
                definition: definition,
                pattern: pattern,
                text: text,
                start: start,
                end_offset: start + byte_size(value),
                value: value,
                score: score,
                validation: validation,
                validation_metadata: metadata,
                opts: opts
              })

            {:cont, {:ok, [result | acc]}}

          {:error, _reason} = error ->
            {:halt, error}

          :drop ->
            {:cont, {:ok, acc}}
        end
    end)
    |> case do
      {:ok, results} -> {:ok, Enum.reverse(results)}
      {:error, _reason} = error -> error
    end
  end

  defp validate_match(definition, pattern, value, nil),
    do: validation_result(definition, pattern, value)

  defp validate_match(definition, pattern, value, label) do
    with {:ok, score, validation, metadata} <- validation_result(definition, pattern, value) do
      evidence = %{context_label: label, context_matched: true, context_words: [label]}
      {:ok, score, validation, Map.merge(metadata, evidence)}
    end
  end

  defp validation_result(definition, pattern, value) do
    invalidate = callback_result(definition.invalidate, value, false)

    if invalid?(invalidate) do
      invalid_pattern_result(pattern)
    else
      validate = callback_result(definition.validate, value, true)
      valid_pattern_result(pattern, validate)
    end
  end

  defp callback_result(nil, _value, default), do: default

  defp callback_result(fun, value, _default) when is_function(fun, 1) do
    fun.(value)
  rescue
    _error -> :callback_failed
  catch
    _kind, _reason -> :callback_failed
  end

  defp invalid?(true), do: true
  defp invalid?(:invalid), do: true
  defp invalid?({:invalid, _metadata}), do: true
  defp invalid?({:error, _reason}), do: true
  defp invalid?(_result), do: false

  defp invalid_pattern_result(%{invalid_score: invalid_score} = pattern)
       when is_number(invalid_score) and invalid_score > 0.0 do
    {:ok, invalid_score, :invalid, pattern_metadata(pattern, %{validation: :invalid})}
  end

  defp invalid_pattern_result(_pattern), do: :drop

  defp valid_pattern_result(_pattern, result) when result in [false, :invalid], do: :drop

  defp valid_pattern_result(pattern, result) when result in [true, :ok, :valid],
    do: {:ok, pattern.score, :valid, pattern_metadata(pattern, %{})}

  defp valid_pattern_result(pattern, {:ok, metadata}) when is_map(metadata),
    do: {:ok, pattern.score, :valid, pattern_metadata(pattern, metadata)}

  defp valid_pattern_result(_pattern, {:ok, _metadata}),
    do: {:error, :invalid_callback_result}

  defp valid_pattern_result(pattern, {:score, score}) when is_number(score),
    do: {:ok, score, :valid, pattern_metadata(pattern, %{validation_score: score})}

  defp valid_pattern_result(pattern, {:ok, score, metadata})
       when is_number(score) and is_map(metadata),
       do: {:ok, score, :valid, pattern_metadata(pattern, metadata)}

  defp valid_pattern_result(_pattern, {:ok, score, _metadata}) when is_number(score),
    do: {:error, :invalid_callback_result}

  defp valid_pattern_result(_pattern, _result), do: :drop

  defp pattern_metadata(pattern, metadata) do
    pattern
    |> Map.take([:requires_context, :context_min_score, :weak, :capture])
    |> Map.merge(metadata)
  end

  defp result(%{
         definition: definition,
         pattern: pattern,
         text: text,
         start: start,
         end_offset: end_offset,
         value: value,
         score: score,
         validation: validation,
         validation_metadata: validation_metadata,
         opts: opts
       }) do
    {:ok, char_start} = Offset.byte_to_char(text, start)
    {:ok, char_end} = Offset.byte_to_char(text, end_offset)
    explain? = Keyword.get(opts, :explain, false)

    %Result{
      entity: definition.entity,
      start: start,
      end: end_offset,
      byte_start: start,
      byte_end: end_offset,
      score: score,
      text: ResultText.maybe_materialize(value, opts),
      source_entity: Atom.to_string(definition.entity),
      recognizer: definition.name,
      explanation:
        explanation(explain?, definition, pattern, score, validation, validation_metadata),
      metadata:
        Map.merge(definition.metadata, %{
          context_words: definition.context,
          char_start: char_start,
          char_end: char_end
        })
        |> Map.merge(validation_metadata)
    }
  end

  defp explanation(false, _definition, _pattern, _score, _validation, _metadata), do: nil

  defp explanation(true, definition, pattern, score, validation, metadata) do
    %Explanation{
      recognizer: definition.name,
      pattern: pattern.name,
      score: score,
      original_score: score,
      validation: validation,
      context_words: [],
      score_context_delta: 0.0,
      metadata: Map.merge(%{custom: true}, metadata)
    }
  end
end
