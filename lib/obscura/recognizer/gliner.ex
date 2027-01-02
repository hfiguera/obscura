defmodule Obscura.Recognizer.GLiNER do
  @moduledoc """
  Optional GLiNER recognizer backed by Ortex and an ONNX model.
  """

  alias Obscura.Analyzer.Explanation
  alias Obscura.Analyzer.Result
  alias Obscura.Internal.AdapterOptions
  alias Obscura.Recognizer.GLiNER.LabelMap
  alias Obscura.Recognizer.GLiNER.Ortex

  @doc """
  Recognizer name.
  """
  @spec name() :: atom()
  def name, do: :gliner

  @doc """
  Supported entities for the default GLiNER label profile.
  """
  @spec supported_entities() :: [atom()]
  def supported_entities, do: LabelMap.supported_entities(:hybrid_core)

  @doc """
  Analyzes text with a GLiNER serving.
  """
  @spec analyze(String.t(), keyword()) :: {:ok, [Result.t()]} | {:error, term()}
  def analyze(text, opts \\ []) when is_binary(text) do
    with :ok <- AdapterOptions.validate(opts, :gliner_recognizer),
         {:ok, serving} <- serving(opts),
         {:ok, spans} <- Ortex.run(serving, text, AdapterOptions.take(opts, :gliner)) do
      {:ok, Enum.map(spans, &to_result/1)}
    end
  end

  @doc """
  Analyzes multiple texts.
  """
  @spec analyze_many([String.t()], keyword()) :: {:ok, [[Result.t()]]} | {:error, term()}
  def analyze_many(texts, opts \\ []) when is_list(texts) do
    with :ok <- AdapterOptions.validate(opts, :gliner_recognizer),
         {:ok, serving} <- serving(opts),
         {:ok, rows} <- Ortex.run_many(serving, texts, AdapterOptions.take(opts, :gliner)) do
      {:ok, Enum.map(rows, fn spans -> Enum.map(spans, &to_result/1) end)}
    end
  end

  defp serving(opts) do
    case Keyword.get(opts, :adapter, :ortex) do
      :ortex -> ortex_serving(opts[:serving], opts)
      adapter -> {:error, {:unsupported_gliner_adapter, adapter}}
    end
  end

  defp ortex_serving(nil, opts), do: Ortex.build(AdapterOptions.take(opts, :ortex))
  defp ortex_serving(%Ortex{} = serving, _opts), do: {:ok, serving}
  defp ortex_serving(other, _opts), do: {:error, {:unsupported_gliner_serving, other}}

  defp to_result(span) do
    %Result{
      entity: span.entity,
      start: span.byte_start,
      end: span.byte_end,
      byte_start: span.byte_start,
      byte_end: span.byte_end,
      score: span.score,
      text: span.text,
      source_entity: span.source_entity,
      recognizer: :gliner,
      explanation: %Explanation{
        recognizer: :gliner,
        pattern: :gliner_span,
        original_score: span.score,
        score: span.score,
        metadata: span.metadata
      },
      metadata: span.metadata
    }
  end
end
