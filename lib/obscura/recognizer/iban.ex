defmodule Obscura.Recognizer.IBAN do
  @moduledoc false
  @behaviour Obscura.Recognizer

  alias Obscura.Recognizer.Pattern
  alias Obscura.Validator.IBAN

  # Scan headers independently so an invalid candidate cannot hide a later start.
  # Starting the match after the country lets the engine search for digits or spaces.
  @header ~r/(?<=\b[A-Za-z]{2}) *+[0-9] *+[0-9]/u
  @lengths Map.new(IBAN.formats(), fn {country, mask} -> {country, byte_size(mask)} end)

  @impl true
  def name, do: :iban

  @impl true
  def supported_entities, do: [:iban]

  @impl true
  def entity, do: :iban

  @impl true
  def analyze(text, opts) do
    Pattern.from_matches(text, candidates(text),
      entity: :iban,
      source_entity: "IBAN_CODE",
      recognizer: :iban,
      pattern: :iban,
      score: 0.85,
      explain: Keyword.get(opts, :explain, false),
      include_text: Keyword.get(opts, :include_text, true),
      allow_list: Keyword.get(opts, :allow_list),
      validate: &validate/1
    )
  end

  @doc false
  @spec candidate?(String.t()) :: boolean()
  def candidate?(value), do: [{0, byte_size(value)}] in candidates(value)

  defp candidates(text) do
    for [{offset, size}] <- Regex.scan(@header, text, return: :index),
        start = offset - 2,
        country = String.upcase(binary_part(text, start, 2), :ascii),
        {:ok, length} <- [Map.fetch(@lengths, country)],
        body = offset + size,
        rest = binary_part(text, body, byte_size(text) - body),
        tail = skip_bban(rest, length) do
      [{start, byte_size(text) - byte_size(tail) - start}]
    end
  end

  defp skip_bban("", 0), do: ""

  defp skip_bban(<<next::utf8, _::binary>> = tail, 0) do
    unless Regex.match?(~r/\w/u, <<next::utf8>>), do: tail
  end

  defp skip_bban(<<space::utf8, rest::binary>>, left) when space in [32, 0xA0, 0x202F],
    do: skip_bban(rest, left)

  defp skip_bban(<<ch, rest::binary>>, left)
       when ch in ?0..?9 or ch in ?a..?z or ch in ?A..?Z,
       do: skip_bban(rest, left - 1)

  defp skip_bban(_, _), do: nil

  defp validate(value) do
    if IBAN.valid?(value) do
      {:ok, %{validator: :iban_checksum}}
    else
      {:error, :invalid_iban}
    end
  end
end
