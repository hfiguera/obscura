defmodule Obscura.Structured.FieldPolicies do
  @moduledoc false

  alias Obscura.Anonymizer
  alias Obscura.Anonymizer.Error
  alias Obscura.Internal.CredentialFields
  alias Obscura.Internal.RedactionOptions

  @sensitive_keys ~w(password password_hash token authorization api_key secret ssn credit_card)a
  @sensitive_fields @sensitive_keys ++ Enum.map(@sensitive_keys, &Atom.to_string/1)

  @spec fetch(map(), term(), boolean()) :: term()
  def fetch(policies, key, redact_credentials?) do
    case Map.fetch(policies, key) do
      {:ok, policy} -> policy
      :error -> default_policy(key, redact_credentials?)
    end
  end

  defp default_policy(key, _redact_credentials?) when key in @sensitive_fields,
    do: {:replace, "[REDACTED]"}

  defp default_policy(key, true) do
    if CredentialFields.sensitive?(key), do: {:replace, "[REDACTED]"}, else: :traverse
  end

  defp default_policy(_key, false), do: :traverse

  # Preserve redaction on repeated keys without passing a parent's permission
  # to keep or traverse a sensitive field down to unrelated values.
  @spec for_descendants(map(), map()) :: map()
  def for_descendants(policies, local) do
    local
    |> Map.reject(fn {_key, policy} -> policy in [:keep, :traverse] end)
    |> Map.merge(policies)
  end

  @spec new(term(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def new(policies, opts) do
    with {:ok, fields} <- to_map(policies) do
      Enum.reduce_while(fields, {:ok, fields}, &validate_entry(&1, &2, opts))
    end
  end

  defp validate_entry({_key, policy}, acc, opts) do
    case validate(policy, opts) do
      :ok -> {:cont, acc}
      {:error, _} = error -> {:halt, error}
    end
  end

  @spec operator_options(map(), keyword()) :: keyword()
  def operator_options(config, opts) do
    opts
    |> RedactionOptions.anonymizer()
    |> Keyword.put(:operators, %{default: config})
  end

  defp to_map(fields) when is_map(fields) and not is_struct(fields), do: {:ok, fields}

  defp to_map(fields) when is_list(fields) do
    if not List.improper?(fields) and Keyword.keyword?(fields) do
      policies = Map.new(fields)

      if map_size(policies) == length(fields),
        do: {:ok, policies},
        else: invalid(:duplicate_field)
    else
      invalid(:expected_map)
    end
  end

  defp to_map(_fields), do: invalid(:expected_map)

  defp validate(policy, _opts) when policy in [:drop, :keep, :traverse], do: :ok

  defp validate({:replace, value}, _opts) when is_binary(value) do
    if String.valid?(value), do: :ok, else: invalid(:invalid_utf8)
  end

  defp validate({:entity, entity}, _opts)
       when is_atom(entity) and entity not in [nil, true, false],
       do: :ok

  defp validate({:operator, config}, opts) do
    with {:ok, _} <- Anonymizer.validate_options(operator_options(config, opts)), do: :ok
  end

  defp validate(_policy, _opts), do: invalid(:invalid_policy)

  defp invalid(reason),
    do: {:error, Error.new(:invalid_operator_option, field: :field_policies, reason: reason)}
end
