defmodule Obscura.Recognizer.USSSN do
  @moduledoc false
  @behaviour Obscura.Recognizer

  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Pattern

  @regex ~r/(?<!\d)\d{3}-\d{2}-\d{4}(?!\d)/
  # A nine-digit number alone can be an order ID. Keep the cue on the
  # same line and outside the span sent to operators and vaults.
  @labeled ~r"""
  \b(?:ssn|social[ \t]+security)\b(?:[ \t]+(?:number\b|no\b\.?))?(?:[ \t]+is\b)?
  (?:[ \t]*[:=\#][ \t]*|[ \t]+)\K
  (?:[0-9]{9}|[0-9]{3}[ ][0-9]{2}[ ][0-9]{4}|[0-9]{3}\.[0-9]{2}\.[0-9]{4}
    |[0-9]{3}[ ][0-9]{3}[ ][0-9]{3})
  (?!\w|[.-][0-9]|[ ][0-9])
  """iux

  @impl true
  def name, do: :us_ssn

  @impl true
  def supported_entities, do: [:us_ssn]

  @impl true
  def entity, do: :us_ssn

  @impl true
  def analyze(text, opts) do
    base = scan(text, @regex, :us_ssn, opts)

    if Deterministic.extended_identifiers?(opts) and Regex.match?(~r/ssn|social/i, text) do
      base ++ scan(text, @labeled, :labeled_ssn, opts)
    else
      base
    end
  end

  defp scan(text, regex, pattern, opts) do
    Pattern.scan(text, regex,
      entity: :us_ssn,
      source_entity: "US_SSN",
      recognizer: :us_ssn,
      pattern: pattern,
      score: 0.85,
      explain: Keyword.get(opts, :explain, false),
      include_text: Keyword.get(opts, :include_text, true),
      allow_list: Keyword.get(opts, :allow_list),
      validate: &validate/1
    )
  end

  defp validate(value) do
    <<area::binary-size(3), group::binary-size(2), serial::binary-size(4)>> =
      String.replace(value, ["-", " ", "."], "")

    area_number = String.to_integer(area)

    cond do
      area in ["000", "666"] or area_number >= 900 ->
        {:error, :invalid_area}

      group == "00" ->
        {:error, :invalid_group}

      serial == "0000" ->
        {:error, :invalid_serial}

      true ->
        {:ok, %{country: :us, context_words: ["ssn", "social security", "tax id"]}}
    end
  end
end
