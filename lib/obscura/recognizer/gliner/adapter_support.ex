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
    with :ok <- AdapterOptions.validate(opts, :gliner) do
      opts
      |> Keyword.put_new(:model, config.model)
      |> Keyword.put_new(:label_profile, config.label_profile)
      |> Keyword.put_new(:threshold, config.threshold)
      |> Keyword.put_new(:max_width, config.max_width)
      |> Keyword.put_new(:max_length, config.max_length)
      |> Keyword.put_new(:per_label_thresholds, config.per_label_thresholds)
      |> Keyword.put_new(:flat_ner, config.flat_ner)
      |> Keyword.put_new(:multi_label, config.multi_label)
      |> Keyword.put_new(:class_token_index, config.class_token_index)
      |> Keyword.put_new(:embed_ent_token, config.embed_ent_token)
      |> Config.new()
    end
  end
end
