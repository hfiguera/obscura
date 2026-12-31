defmodule Obscura.Input do
  @moduledoc false

  alias Obscura.Internal.ResultText

  @spec validate_text(term()) :: :ok | {:error, atom()}
  def validate_text(text) when is_binary(text) do
    if String.valid?(text), do: :ok, else: {:error, :invalid_utf8}
  end

  def validate_text(_text), do: {:error, :invalid_text}

  # Detach slices before grouping, building artifacts or spawning recognizers.
  # Reuse the original list when all inputs have independent storage.
  @spec prepare_texts(term()) :: {:ok, [String.t()]} | {:error, atom()}
  def prepare_texts(texts) do
    with :ok <- validate_texts(texts) do
      if Enum.any?(texts, &ResultText.borrowed?/1),
        do: {:ok, Enum.map(texts, &detach_text/1)},
        else: {:ok, texts}
    end
  end

  @spec detach_text(binary()) :: binary()
  def detach_text(text) when is_binary(text), do: ResultText.own_term(text)

  @spec validate_texts(term()) :: :ok | {:error, atom()}
  def validate_texts(texts) when is_list(texts) do
    cond do
      List.improper?(texts) -> {:error, :invalid_analyze_many_texts}
      not Enum.all?(texts, &is_binary/1) -> {:error, :invalid_analyze_many_texts}
      Enum.all?(texts, &String.valid?/1) -> :ok
      true -> {:error, :invalid_utf8}
    end
  end

  def validate_texts(_texts), do: {:error, :invalid_analyze_many_texts}
end
