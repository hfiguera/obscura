defmodule Obscura.Internal.Options do
  @moduledoc false

  alias Obscura.ConfigurationError

  @type result :: :ok | {:error, ConfigurationError.t()}

  # Validate the original list before Keyword.put, merge or take can hide a
  # duplicate or discard a typo. Never copy a malformed entry into an error.
  @spec validate(term(), [atom()]) :: result()
  def validate([], _allowed), do: :ok
  def validate(opts, allowed), do: check(opts, allowed, [])

  defp check([], _allowed, _seen), do: :ok

  # The allowed keys bound the number of entries we can accumulate.
  defp check([{key, _value} | rest], allowed, seen) when is_atom(key) do
    cond do
      key in seen ->
        {:error, %ConfigurationError{code: :duplicate_option, option: key}}

      key in allowed ->
        check(rest, allowed, [key | seen])

      true ->
        {:error,
         %ConfigurationError{
           code: :unknown_option,
           option: key,
           suggestion: suggest(key, allowed)
         }}
    end
  end

  defp check(_opts, _allowed, _seen), do: {:error, %ConfigurationError{code: :invalid_options}}

  @spec validate!(term(), [atom()]) :: :ok
  def validate!(opts, allowed) do
    case validate(opts, allowed) do
      :ok -> :ok
      {:error, error} -> raise ArgumentError, Exception.message(error)
    end
  end

  @spec invalid(atom()) :: result()
  def invalid(key), do: {:error, %ConfigurationError{code: :invalid_option, option: key}}

  @spec booleans(keyword(), [atom()]) :: result()
  def booleans(opts, keys) do
    case Enum.find(keys, &(not is_boolean(Keyword.get(opts, &1, false)))) do
      nil -> :ok
      key -> invalid(key)
    end
  end

  defp suggest(key, allowed) do
    name = Atom.to_string(key)

    allowed
    |> Enum.map(&{String.jaro_distance(name, Atom.to_string(&1)), &1})
    |> Enum.max(fn -> {0, nil} end)
    |> case do
      {score, match} when score >= 0.82 -> match
      _ -> nil
    end
  end
end
