defmodule Obscura.Recognizer.Organization do
  @moduledoc """
  Recognizes organization names with an explicit suffix in a byline.
  """

  @behaviour Obscura.Recognizer

  alias Obscura.Analyzer.Result
  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.Deterministic

  # Match the complete organization first. Rejecting only the last word in
  # the person regex would let it backtrack and claim a shorter prefix.
  @word ~S"[A-Z][\p{L}'-]+"
  @name_word ~S"[\p{Lu}][\p{L}'-]+"
  @credential "(?:#{Obscura.Recognizer.Title.credential_pattern()}|M\\.D\\b|Ph\\.D\\b)"
  @legal ~S"(?=[A-Z])(?i:Inc|Incorporated|LLC|LLP|Ltd|Limited|Corp|Corporation|Company|PLC)"
  @institution ~S"Bank|University|Hospital|College|Foundation|Institute|Association"
  @business ~S"Consulting|Management|Partners|Logistics|Insurance|Media|Marketing|Brokerage|Services|Solutions|Group|Industries|Technologies"
  @sector "(?=[A-Z])(?i:#{@institution}|#{@business})"
  @person_only ~r/\bby\s+(?<person>#{@word}(?:\s+#{@word}){1,2}(?:\s+MD)?)\b/u

  # Only a two-word sector match can cut a three-part name short, as in
  # "Alex Bank Smith". Keep legal endings and longer organizations intact
  # before job titles, but leave ", Company Secretary" outside the name.
  @by_name ~r"""
  \bby\s+
  (?:
    (?!#{@word}(?:\h+#{@name_word}){1,2},\h+(?i:Company)\h+(?:\p{Lu}|secretary\b|director\b))
    (?<organization>
      #{@word}
      (?>
        (?:\h+#{@word}){1,4} (?: ,?\h+ #{@legal} | \h+ #{@sector} )\b
        | ,?\h+ #{@legal}\b
        | \h+ #{@sector} (?!\h+#{@name_word})
      )
    )
    (?![-']|,?\h+(?=[A-Z])#{@credential})
    |
    (?<person>
      #{@word}\s+#{@name_word}
      (?:\s+(?!Ph\.D\b)#{@name_word})?
      (?:\s+(?=[A-Z])#{@credential})?
    )
  )\b
  """ux

  @impl true
  def name, do: :organization

  @impl true
  def supported_entities, do: [:organization]

  @impl true
  def entity, do: :organization

  @impl true
  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    if Deterministic.enabled?(opts, :organization) do
      for {start, length} <- by_names(text, :organization, opts) do
        %Result{
          entity: :organization,
          start: start,
          end: start + length,
          byte_start: start,
          byte_end: start + length,
          text: ResultText.maybe_materialize_slice(text, start, start + length, opts),
          score: 0.77,
          source_entity: "ORGANIZATION",
          recognizer: :organization,
          metadata: %{pattern: :by_organization}
        }
      end
    else
      []
    end
  end

  @doc false
  @spec by_names(String.t(), :organization | :person, keyword()) :: [
          {non_neg_integer(), pos_integer()}
        ]
  def by_names(text, entity, opts) do
    pattern = if Deterministic.enabled?(opts, :organization), do: @by_name, else: @person_only

    for [{start, length}] <- Regex.scan(pattern, text, capture: [entity], return: :index),
        start >= 0,
        do: {start, length}
  end
end
