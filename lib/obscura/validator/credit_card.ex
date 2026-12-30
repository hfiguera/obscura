defmodule Obscura.Validator.CreditCard do
  @moduledoc false

  alias Obscura.Validator.Luhn

  # One optional separator between digits. The final digit ends the span.
  @number "[0-9](?:(?:[ -]|\u00A0|\u202F)?[0-9]){11,18}"
  @candidate Regex.compile!("(?<![0-9])" <> @number <> "(?![0-9])")
  @complete Regex.compile!("\\A" <> @number <> "\\z")

  @spec pattern() :: Regex.t()
  def pattern, do: @candidate

  @spec candidate?(String.t()) :: boolean()
  def candidate?(value), do: Regex.match?(@complete, value)

  @spec digits(String.t()) :: String.t()
  def digits(value), do: String.replace(value, [" ", "-", "\u00A0", "\u202F"], "")

  @spec valid?(String.t()) :: boolean()
  def valid?(value), do: candidate?(value) and Luhn.valid?(digits(value))
end
