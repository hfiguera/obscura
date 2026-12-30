defmodule Obscura.Anonymizer do
  @moduledoc """
  String anonymizer facade for validated operators.

  Unknown and duplicate option keys return `Obscura.ConfigurationError`.
  Invalid operator configuration returns `{:error, %Obscura.Anonymizer.Error{}}`
  without a partially anonymized result.
  """

  alias Obscura.Anonymizer.Engine
  alias Obscura.Internal.RedactionOptions

  @doc """
  Applies configured operators to analyzer results or fixture-compatible spans.
  """
  @spec anonymize(String.t(), [map() | struct()], keyword()) ::
          {:ok, Obscura.Anonymizer.Result.t()} | {:error, term()}
  def anonymize(text, spans, opts \\ []) when is_binary(text) and is_list(spans) do
    with :ok <- RedactionOptions.validate(opts, :anonymize),
         do: Engine.anonymize(text, spans, opts)
  end

  @doc false
  @spec validate_options(keyword()) ::
          {:ok, map()} | {:error, Obscura.Anonymizer.Error.t() | Obscura.ConfigurationError.t()}
  def validate_options(opts) do
    with :ok <- RedactionOptions.validate(opts, :anonymize), do: Engine.validate_options(opts)
  end
end
