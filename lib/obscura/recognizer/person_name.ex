defmodule Obscura.Recognizer.PersonName do
  @moduledoc """
  Context-limited deterministic person-name recognizer.

  Token context identifies names in prose. Structured contact blocks,
  honorifics and bylines have their own layout rules.
  Broad person extraction remains a model task.
  """

  @behaviour Obscura.Recognizer

  alias Obscura.Analyzer.Result
  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Organization
  alias Obscura.Recognizer.PersonName.Context
  alias Obscura.Recognizer.PersonName.Tokens
  alias Obscura.Recognizer.Postal

  # A colon can introduce dialogue after a wrapped surname. Only treat
  # recognized field labels as boundaries.
  @field Fields.person_field_pattern()
  @line_break ~S"\h*\R\s*"
  @wrap "#{@line_break}(?!#{@field})"
  @name_gap "(?:\\h+|#{@wrap})"
  @title_word ~S"[\p{Lu}][\p{L}'-]+"
  @credential Obscura.Recognizer.Title.credential_pattern()
  @company_line ~S"(?i:(?:[\p{L}'-]+\h+){1,6}(?:Industries|Technologies|Corporation|Company|Corp|Inc|Ltd|LLC))\.?\h*(?:\R|\z)"

  # A capitalized word following a wrapped surname can be a second
  # surname or the start of an email. Only skip lines with a company suffix.
  @title_name ~r"""
  \b(?i:#{Obscura.Recognizer.Title.honorific_pattern()})#{@name_gap}
  (
    #{@title_word}
    (?: #{@name_gap} #{@title_word}
      (?: \h+ #{@title_word}
        | #{@wrap} (?!#{@company_line}) #{@title_word}
          (?: \h+ (?!#{@field}|#{@credential}) #{@title_word} )?
      )?
    )?
  )
  """ux

  @billing_name ~r"""
  billing\ address:\s*
  (
    [a-z][a-z'-]+
    (?: (?:#{@name_gap}[a-z][a-z'-]+){1,3}
      | (?=#{@name_gap}[a-z0-9._%+-]+@)
      | (?=#{@line_break}#{@field})
    )
  )
  """iux

  @prefixed_contact_name ~r/\A\?\?\?\s+([^\n]+)\n\?\?\?/u
  @postal_block_name ~r/\A(?![^\n]*address:)([^\n]+)\n\n\s*\d+\s+/iu
  @contact_org_name ~r/\A([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})\n[^\n]+\n\d/iu

  @layouts [
    {@title_name, :title_prefix},
    {@billing_name, :billing_address_name},
    {@prefixed_contact_name, :prefixed_contact_block},
    {@postal_block_name, :postal_block},
    {@contact_org_name, :contact_org_name}
  ]

  @impl true
  def name, do: :person_name

  @impl true
  def supported_entities, do: [:person]

  @impl true
  def entity, do: :person

  @impl true
  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    if Deterministic.enabled?(opts, :person) do
      layouts =
        for {regex, pattern} <- @layouts,
            [_, span] <- Regex.scan(regex, text, return: :index),
            do: {pattern, span}

      bylines = for span <- Organization.by_names(text, :person, opts), do: {:by_person, span}
      {words, windows} = Context.windows(text)
      matches = layouts ++ bylines
      emails = if windows == [] and matches == [], do: %{}, else: Fields.email_ends(text, opts)
      names = Tokens.matches(text, words, windows, emails) ++ matches

      for {pattern, {start, len}} <- names,
          size = name_length(text, start, len, pattern, emails),
          size > 0 do
        result(text, {start, size}, pattern, opts)
      end
    else
      []
    end
  end

  # Postal captures may contain unparsed sensitive text. Keep the entire
  # range for Postal.capture/3 to separate ownership from fallback coverage.
  defp name_length(_, _, len, pattern, _)
       when pattern in [:postal_block, :prefixed_contact_block],
       do: len

  defp name_length(text, start, len, _, emails) do
    name = binary_part(text, start, len)

    # Read the original tail because a capture can end inside a field
    # label or an email username. An @ alone can introduce a time.
    Regex.scan(~r/\S+/u, name, return: :index)
    |> Enum.with_index()
    |> Enum.find_value(len, fn {[{offset, _}], index} ->
      if Fields.person_boundary?(text, start + offset, emails, index >= 2) do
        name |> binary_part(0, offset) |> String.trim_trailing() |> byte_size()
      end
    end)
  end

  # Wrapped titles and billing names can cross a field boundary just
  # like free-form postal lines. Keep the complete capture protected.
  defp result(text, span, pattern, opts)
       when pattern in [
              :postal_block,
              :prefixed_contact_block,
              :title_prefix,
              :billing_address_name
            ] do
    field = Postal.capture(text, span, :person)
    text |> build_result(field.span, pattern, opts) |> Fields.attach(field)
  end

  defp result(text, span, pattern, opts), do: build_result(text, span, pattern, opts)

  defp build_result(text, {start, byte_length}, pattern, opts) do
    %Result{
      entity: :person,
      start: start,
      end: start + byte_length,
      byte_start: start,
      byte_end: start + byte_length,
      score: 0.77,
      text: ResultText.maybe_materialize_slice(text, start, start + byte_length, opts),
      source_entity: "PERSON",
      recognizer: :person_name,
      metadata: %{pattern: pattern, context: :person_name}
    }
  end
end
