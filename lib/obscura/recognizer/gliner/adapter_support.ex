defmodule Obscura.Recognizer.GLiNER.AdapterSupport do
  @moduledoc false

  alias Obscura.Internal.AdapterOptions
  alias Obscura.Recognizer.Batch
  alias Obscura.Recognizer.GLiNER.Config

  @spec run_many(Config.t(), [String.t()], keyword(), (String.t(), Config.t() ->
                                                         {:ok, [map()]} | {:error, term()})) ::
          {:ok, [[map()]]} | {:error, term()}
  def run_many(config, texts, opts, run) do
    with {:ok, override} <- merge_config(config, opts) do
      Batch.run_many(texts, &run.(&1, override))
    end
  end

  @spec merge_config(Config.t(), keyword()) :: {:ok, Config.t()} | {:error, term()}
  def merge_config(config, []), do: {:ok, config}

  def merge_config(config, opts) do
    with :ok <- AdapterOptions.validate(opts, :gliner),
         defaults = for(key <- AdapterOptions.keys(:gliner), do: {key, Map.fetch!(config, key)}),
         {:ok, merged} <- Config.new(Keyword.merge(defaults, opts)) do
      # The checkpoint determines the tensor layout for every request.
      {:ok, %{merged | span_mode: config.span_mode}}
    end
  end
end
