defmodule Obscura.Recognizer.Pattern do
  @moduledoc """
  Helpers for regex-backed Phase 1 recognizers.
  """

  alias Obscura.Analyzer.Explanation
  alias Obscura.Analyzer.Result
  alias Obscura.Internal.Offset
  alias Obscura.Internal.ResultText

  @type validation_fun :: (String.t() -> :ok | {:ok, map()} | {:error, term()})

  @doc """
  Scans text and returns analyzer results for valid regex matches.
  """
  @spec scan(String.t(), Regex.t(), keyword()) :: [Result.t()]
  def scan(text, regex, opts) do
    from_matches(text, Regex.scan(regex, text, return: :index), opts)
  end

  @doc false
  @spec from_matches(String.t(), [[{non_neg_integer(), non_neg_integer()}]], keyword()) ::
          [Result.t()]
  def from_matches(_text, [], _opts), do: []

  def from_matches(text, matches, opts) do
    entity = Keyword.fetch!(opts, :entity)
    source_entity = Keyword.fetch!(opts, :source_entity)
    recognizer = Keyword.fetch!(opts, :recognizer)
    pattern = Keyword.fetch!(opts, :pattern)
    score = Keyword.fetch!(opts, :score)
    explain? = Keyword.get(opts, :explain, false)
    include_text? = Keyword.get(opts, :include_text, true)
    allow_list = Keyword.get(opts, :allow_list)
    validate = Keyword.get(opts, :validate, fn _value -> :ok end)

    Enum.flat_map(matches, fn [{start, match_length} | _captures] ->
      value = binary_part(text, start, match_length)
      {final_start, trimmed_value} = trim_leading(start, value)
      final_value = Keyword.get(opts, :trim_trailing, &trim_trailing/1).(trimmed_value)
      final_end = final_start + byte_size(final_value)

      build_result(text, final_value, final_start, final_end,
        entity: entity,
        source_entity: source_entity,
        recognizer: recognizer,
        pattern: pattern,
        score: score,
        explain: explain?,
        include_text: include_text?,
        allow_list: allow_list,
        validate: validate
      )
    end)
  end

  defp build_result(_text, "", _start, _end_offset, _opts), do: []

  defp build_result(text, value, start, end_offset, opts) do
    validate = Keyword.fetch!(opts, :validate)

    case validate.(value) do
      :ok ->
        [result(text, value, start, end_offset, opts, :valid, %{})]

      {:ok, metadata} ->
        [result(text, value, start, end_offset, opts, :valid, metadata)]

      {:error, _reason} ->
        []
    end
  end

  defp result(text, value, start, end_offset, opts, validation, metadata) do
    entity = Keyword.fetch!(opts, :entity)
    recognizer = Keyword.fetch!(opts, :recognizer)
    pattern = Keyword.fetch!(opts, :pattern)
    score = Keyword.fetch!(opts, :score)
    explain? = Keyword.fetch!(opts, :explain)

    %Result{
      entity: entity,
      start: start,
      end: end_offset,
      byte_start: start,
      byte_end: end_offset,
      score: score * score_adjustment(text, start, end_offset),
      text: ResultText.maybe_materialize(value, opts),
      source_entity: Keyword.fetch!(opts, :source_entity),
      recognizer: recognizer,
      explanation: explanation(explain?, recognizer, pattern, score, validation, metadata),
      metadata: metadata
    }
  end

  defp explanation(false, _recognizer, _pattern, _score, _validation, _metadata), do: nil

  defp explanation(true, recognizer, pattern, score, validation, metadata) do
    %Explanation{
      recognizer: recognizer,
      pattern: pattern,
      score: score,
      original_score: score,
      validation: validation,
      context_words: [],
      score_context_delta: 0.0,
      metadata: metadata
    }
  end

  defp score_adjustment(text, start, end_offset) do
    with {:ok, value} <- Offset.slice_bytes(text, start, end_offset),
         true <- byte_size(value) > 0 do
      1.0
    else
      _other -> 0.0
    end
  end

  defp trim_leading(start, value) do
    trimmed = String.trim_leading(value)
    {start + byte_size(value) - byte_size(trimmed), trimmed}
  end

  defp trim_trailing(value) do
    value
    |> String.trim_trailing()
    |> String.trim_trailing(".,;:")
    |> String.trim_trailing(")")
  end
end
