defmodule Obscura.Recognizer.Organization do
  @moduledoc """
  Recognizes organization names with an explicit suffix in a byline.
  """

  @behaviour Obscura.Recognizer

  alias Obscura.Analyzer.Result
  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Fields

  # Match the complete organization first. Rejecting only the last word in
  # the person regex would let it backtrack and claim a shorter prefix.
  @field Fields.person_field_pattern()
  @word ~S"[A-Z][\p{L}'-]+"
  @name_word ~S"[\p{Lu}][\p{L}'-]+"
  @credential "(?:#{Obscura.Recognizer.Title.credential_pattern()}|M\\.D\\b|Ph\\.D\\b)"
  @legal ~S"(?=[A-Z])(?i:Inc|Incorporated|LLC|LLP|Ltd|Limited|Corp|Corporation|Company(?!\h*[:=：])|PLC)"
  @institution ~S"Bank|University|Hospital|College|Foundation|Institute|Association"
  @business ~S"Consulting|Management|Partners|Logistics|Insurance|Media|Marketing|Brokerage|Services|Solutions|Group|Industries|Technologies"
  @sector "(?=[A-Z])(?i:#{@institution}|#{@business})"

  # Only a two-word sector match can cut a three-part name short, as in
  # "Alex Bank Smith". Keep legal endings and longer organizations intact
  # before job titles, but leave ", Company Secretary" outside the name.
  @company ~r"""
  (?!#{@word}(?:\h+#{@name_word}){1,2},\h+(?i:Company)\h+(?:\p{Lu}|secretary\b|director\b))
  #{@word}
  (?>
    (?:\h+#{@word}){1,4} (?: ,?\h+ #{@legal} | \h+ #{@sector} )\b
    | ,?\h+ #{@legal}\b
    | \h+ #{@sector} (?!\h+(?!#{@field})#{@name_word})
  )
  (?![-']|,?\h+(?=[A-Z])#{@credential})\b
  """ux

  # A line break may wrap a surname or start a separate field. Require a
  # complete, suffix-qualified company line before treating it as an affiliation.
  @affiliation ~r/#{Regex.source(@company)}(?=\.?\h*(?:\R|\z))/ux
  @wrap ~S"\h*\R\h*"
  @boundary "(?:#{@field}|#{Regex.source(@affiliation)})"
  # Field labels can follow a space or tab. Only line breaks can separate
  # an affiliation, since an inline suffix may belong to the author.
  @inline_field "\\h+#{@field}"
  @gap "(?:\\h+(?!#{@field})|#{@wrap}(?!#{@boundary}))"
  @person_only ~r/\bby\s+(?<person>#{@word}(?:#{@gap}#{@word}){1,2}(?:\h+MD)?)\b/ux
  @by_name ~r"""
  \bby\s+
  (?:
    (?<organization>#{Regex.source(@company)})
    |
    (?<person>
      #{@word}
      (?:
        #{@gap}#{@name_word}
        (?:#{@gap}(?!Ph\.D\b)#{@name_word})?
        (?:\h+(?=[A-Z])#{@credential})?
        | (?=#{@inline_field}|#{@wrap}#{@boundary})
      )
    )\b
    (?:#{@wrap}(?<affiliation>#{Regex.source(@affiliation)}))?
  )
  """ux

  @suffix ~r/\A(?:#{@legal}|#{@sector})\z/u

  # Some sector terms are also surnames. The person recognizer can
  # resolve these with personal context. Bylines keep the company rule.
  @doc false
  def suffix_role("bank"), do: :ambiguous

  def suffix_role(word) do
    if Regex.match?(@suffix, String.capitalize(word)), do: :organization, else: :none
  end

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

    groups = if entity == :organization, do: [:organization, :affiliation], else: [:person]

    for matches <- Regex.scan(pattern, text, capture: groups, return: :index),
        {start, length} <- matches,
        start >= 0,
        do: {start, length}
  end
end
