defmodule Obscura.ConfigurationError do
  @moduledoc """
  A rejected option list. Only option names are included, never values.

  Match on `code` and `option`. A spelling suggestion is advisory and is
  never applied automatically.
  """
  @enforce_keys [:code]
  defexception [:code, :option, :suggestion]

  @type t :: %__MODULE__{
          code: :unknown_option | :duplicate_option | :invalid_options | :invalid_option,
          option: atom() | nil,
          suggestion: atom() | nil
        }

  @impl Exception
  def message(%{code: :invalid_options}), do: "expected a keyword list"
  def message(%{code: :invalid_option, option: key}), do: "invalid option #{inspect(key)}"
  def message(%{code: :duplicate_option, option: key}), do: "duplicate option #{inspect(key)}"

  def message(%{code: :unknown_option, option: key, suggestion: suggestion}) do
    hint = if suggestion, do: ". Did you mean #{inspect(suggestion)}?", else: ""
    "unknown option #{inspect(key)}" <> hint
  end
end
