defmodule Obscura.Logger do
  @moduledoc """
  Logger-safe helpers for redacting terms before applications log them.

  Known credential fields are replaced in full by default, independently of
  the selected entities. Explicit field policies take precedence. A bounded
  second pass checks keys and non-binary values before inspection. Dry runs
  are rejected. On error, omit the data from the log.
  """

  alias Obscura.Anonymizer.Error
  alias Obscura.Internal.LogSafety
  alias Obscura.Telemetry

  @doc """
  Redacts Logger metadata while preserving keyword-list or map shape.
  Unsafe keyword entries are omitted. Remaining entries retain their order
  and duplicate keys.
  """
  @spec redact_metadata(keyword() | map(), keyword()) ::
          {:ok, keyword() | map()} | {:error, term()}
  def redact_metadata(metadata, opts \\ []) when is_list(opts) do
    start = System.monotonic_time()

    result =
      with {:ok, redacted} <- redact_term(metadata, opts) do
        if is_map(redacted) or Keyword.keyword?(redacted),
          do: {:ok, redacted},
          else: {:error, :invalid_metadata}
      end

    Telemetry.execute(
      Keyword.get(opts, :telemetry, true),
      [:obscura, :logger, :redact_metadata, :stop],
      %{duration: System.monotonic_time() - start},
      %{status: status(result), input_type: input_type(metadata), result_count: 0}
    )

    result
  end

  @doc """
  Redacts a term for logging. Opaque values are replaced with `[FILTERED]`.
  Returns `{:error, :log_safety_limit_exceeded}` if the additional checks
  would exceed the logging limits.
  """
  @spec redact_term(term(), keyword()) :: {:ok, term()} | {:error, term()}
  def redact_term(term, opts \\ []) when is_list(opts) do
    with :ok <- validate_options(opts),
         {:ok, result} <-
           Obscura.Structured.redact(term, LogSafety.redaction_options(opts)) do
      sanitize(result.data)
    end
  end

  @doc """
  Safely inspects a redacted term.
  """
  @spec safe_inspect(term(), keyword()) :: {:ok, String.t()} | {:error, term()}
  def safe_inspect(term, opts \\ []) when is_list(opts) do
    with {:ok, redacted} <- redact_term(term, opts) do
      {:ok, inspect(redacted)}
    end
  end

  defp validate_options(opts) do
    if LogSafety.redaction_enabled?(opts),
      do: :ok,
      else:
        {:error, Error.new(:invalid_operator_option, field: :dry_run, reason: :expected_false)}
  end

  defp sanitize(data) do
    with true <- LogSafety.within_budget?(data, :logger),
         {:ok, entities} <- LogSafety.key_entities() do
      {:ok, LogSafety.sanitize(data, entities, :logger)}
    else
      false -> {:error, :log_safety_limit_exceeded}
      {:error, _reason} = error -> error
    end
  end

  defp status({:ok, _value}), do: :ok
  defp status({:error, _reason}), do: :error

  defp input_type(value) when is_map(value), do: :map
  defp input_type(value) when is_list(value), do: :list
  defp input_type(_value), do: :term
end
