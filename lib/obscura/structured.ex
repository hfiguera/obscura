defmodule Obscura.Structured do
  @moduledoc """
  Public structured data redaction API.
  """

  alias Obscura.Internal.Options
  alias Obscura.Internal.RedactionOptions
  alias Obscura.Structured.Engine

  @doc """
  Recursively analyzes structured data and returns redaction items.
  """
  @spec analyze(term(), keyword()) :: {:ok, [Obscura.Structured.Item.t()]} | {:error, term()}
  def analyze(data, opts \\ []) do
    with :ok <- RedactionOptions.validate(opts, :structured),
         :ok <- Options.booleans(opts, [:dry_run]),
         {:ok, result} <- Engine.redact(data, Keyword.put(opts, :dry_run, true)) do
      {:ok, result.items}
    end
  end

  @doc """
  Recursively redacts structured data.
  """
  @spec redact(term(), keyword()) :: {:ok, Obscura.Structured.Result.t()} | {:error, term()}
  def redact(data, opts \\ []) do
    with :ok <- RedactionOptions.validate(opts, :structured), do: Engine.redact(data, opts)
  end

  @doc false
  @spec redact_derived(struct(), keyword(), keyword()) ::
          {:ok, term(), [Obscura.Structured.Item.t()]} | {:error, term()}
  def redact_derived(struct, derive_opts, runtime_opts) do
    with :ok <- RedactionOptions.validate(runtime_opts, :protocol) do
      Engine.redact_derived(struct, Keyword.get(derive_opts, :fields, []), runtime_opts)
    end
  end
end
