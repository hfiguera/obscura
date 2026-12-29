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
  @person ~s"#{@word}(?:\\s+#{@word}){1,2}(?:\\s+MD)?"
  @legal ~S"Inc|Incorporated|LLC|LLP|Ltd|Limited|Corp|Corporation|Company|PLC"
  @institution ~S"Bank|University|Hospital|College|Foundation|Institute|Association"
  @business ~S"Consulting|Management|Partners|Logistics|Insurance|Media|Marketing|Brokerage|Services|Solutions|Group|Industries|Technologies"
  @person_only ~r/\bby\s+(?<person>#{@person})\b/u
  @by_name ~r"""
  \bby\s+
  (?:
    (?<organization>
      #{@word}(?:\h+#{@word}){0,4}
      (?: ,?\h+(?=[A-Z])(?i:#{@legal}) | \h+(?=[A-Z])(?i:#{@institution}|#{@business}) )
    )
    (?![-']|,?\h+MD\b)
    |
    (?<person>#{@person})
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
