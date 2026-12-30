defmodule Obscura.Validator.IBAN do
  @moduledoc """
  National IBAN layouts from the SWIFT ISO 13616 registry and MOD-97-10.
  """

  @registry "priv/obscura/iban_formats.csv"
  @external_resource @registry

  # One character per BBAN position: numeric, alphabetic or alphanumeric.
  @formats @registry
           |> File.stream!()
           |> Stream.drop(1)
           |> Map.new(fn row ->
             [country, length, mask] = String.split(String.trim(row), ",")
             true = byte_size(mask) + 4 == String.to_integer(length)
             true = Regex.match?(~r/\A[A-Z]{2}\z/, country) and Regex.match?(~r/\A[nac]+\z/, mask)
             {country, mask}
           end)

  @doc false
  @spec formats() :: %{String.t() => String.t()}
  def formats, do: @formats

  @doc """
  Checks the country-specific length and character classes, then the international checksum.
  """
  @spec valid?(String.t()) :: boolean()
  def valid?(iban) when is_binary(iban) do
    normalized = iban |> String.replace([" ", "\u00A0", "\u202F"], "") |> String.upcase(:ascii)

    with <<country::binary-size(2), check::binary-size(2), bban::binary>> <- normalized,
         {:ok, mask} <- Map.fetch(@formats, country),
         true <- byte_size(bban) == byte_size(mask),
         true <- valid_check_digits?(check),
         true <- matches?(bban, mask) do
      remainder(country <> check, remainder(bban, 0)) == 1
    else
      _ -> false
    end
  end

  def valid?(_), do: false

  # Only 02 through 98 are canonical, even if another pair has the same remainder.
  defp valid_check_digits?(<<a, b>>) when a in ?0..?9 and b in ?0..?9,
    do: ((a - ?0) * 10 + b - ?0) in 2..98

  defp valid_check_digits?(_), do: false

  defp matches?(<<>>, <<>>), do: true

  defp matches?(<<ch, rest::binary>>, <<type, mask::binary>>)
       when (type in [?n, ?c] and ch in ?0..?9) or (type in [?a, ?c] and ch in ?A..?Z),
       do: matches?(rest, mask)

  defp matches?(_, _), do: false

  defp remainder(<<>>, acc), do: acc

  defp remainder(<<digit, rest::binary>>, acc) when digit in ?0..?9,
    do: remainder(rest, rem(acc * 10 + digit - ?0, 97))

  defp remainder(<<letter, rest::binary>>, acc),
    do: remainder(rest, rem(acc * 100 + letter - ?A + 10, 97))
end
