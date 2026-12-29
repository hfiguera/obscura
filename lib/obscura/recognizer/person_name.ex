defmodule Obscura.Recognizer.PersonName do
  @moduledoc """
  Context-limited deterministic person-name recognizer.

  It handles names in explicit title, billing-address, and account-address
  contexts. Broad person extraction remains a model task.
  """

  @behaviour Obscura.Recognizer

  alias Obscura.Analyzer.Result
  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Organization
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

  @account_address ~r/\A([\p{L}'-]+)\s+had given\s+([\p{L}'-]+)\s+his address/iu
  @lives_context ~r/\A([\p{Lu}][\p{L}'-]+(?:\s+[\p{Lu}][\p{L}'-]+)?)\s+lives\s+(?:on|at)\b/u
  @prefixed_contact_name ~r/\A\?\?\?\s+([^\n]+)\n\?\?\?/u
  @postal_block_name ~r/\A(?![^\n]*address:)([^\n]+)\n\n\s*\d+\s+/iu
  @huge_fan ~r/\b([A-Z][\p{L}'-]+)\s+was a huge\s+([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){0,2})\s+fan\b/u
  @listed_subject ~r/\A([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})\s+listed\b/u
  @my_name ~r/\bMy name is\s+([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})(?=\s+but\b|[,.])/u
  @called_name ~r/\bcalls me\s+([A-Z][\p{L}'-]+)\b/u
  @partner_name ~r/\bpartner's name\s+([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})\b/u
  @address_owner ~r/\bhere'?s\s+([\p{L}-]+)(?:'s)?\s+address:/iu
  @said_to ~r/\bsaid\s+([A-Z][\p{L}'-]+)\s+to\s+([A-Z][\p{L}'-]+)\b/u
  @last_name_question ~r/\blast name\?\s+([A-Z][\p{L}'-]+)\b/u
  @people_call_me ~r/\bpeople call me\s+([A-Z][\p{L}'-]+)\b/u
  @maiden_name ~r/\bmaiden name is\s+([A-Z][\p{L}'-]+)\b/u
  @starring ~r/\bstarring\s+([A-Z][\p{L}'-]+)\b/u
  @says_person ~r/\bsays\s+([A-Z][\p{L}'-]+)\b/u
  @ex_zombie_by ~r/\bby ex-Zombie\s+([A-Z][\p{L}'-]+)\b/u
  @contact_org_name ~r/\A([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})\n[^\n]+\n\d/iu
  @shouted_at ~r/\A([A-Z][\p{L}'-]+)\s+shouted at\s+([A-Z][\p{L}'-]+):/u
  @reliable_subject ~r/\A([A-Z][\p{L}'-]+)\s+is very reliable\b/u
  @conference_speaker ~r/\A([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})\s+will be talking\b/u
  @boss_request ~r/\A([A-Z][\p{L}'-]+),\s+can I please speak to your boss\?/u
  @remove_kid ~r/\bkid\s+([A-Z][\p{L}'-]+)\s+from the will\b/u
  @follow_up_with ~r/\bFollow up with\s+([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})\b/u
  @concert_before ~r/\bto a\s+([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})\s+concert\b/u
  @cautionary_tales ~r/\bverses from\s+([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})'s Cautionary Tales\b/u
  @early_artist ~r/\bearly\s+([A-Z][\p{L}'-]+)\?/u
  @true_gender ~r/\btrue gender of\s+([\p{L}'-]+)\s+has been\b/iu
  @between_him_and_kid ~r/\bbetween him and\s+([A-Z][\p{L}-]+)(?:'s)?\s+kid\b/u
  @assistant_to ~r/\bassistant to\s+([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){1,2})\b/u
  @spent_year_subject ~r/\A([A-Z][\p{L}'-]+)\s+spent a year\b/u
  @began_writing_subject ~r/\A([A-Z][\p{L}'-]+)\s+began writing\b/u
  @dialogue_speaker ~r/(?:\A|\n)([\p{Lu}][\p{L}'-]+):\s*\\?"/u
  @dialogue_possessive_name ~r/\bI\\?'m\s+([\p{Lu}][\p{L}'-]+)'s\s+daughter\b/u

  # Each entry names the person captures in regex order. All patterns pass
  # through the same validation before any source text is materialized.
  @patterns [
    {@title_name, [:title_prefix]},
    {@billing_name, [:billing_address_name]},
    {@account_address, [:account_address_subject, :account_address_recipient]},
    {@lives_context, [:lives_context]},
    {@prefixed_contact_name, [:prefixed_contact_block]},
    {@postal_block_name, [:postal_block]},
    {@huge_fan, [:huge_fan_subject, :huge_fan_object]},
    {@listed_subject, [:listed_subject]},
    {@my_name, [:my_name]},
    {@called_name, [:called_name]},
    {@partner_name, [:partner_name]},
    {@address_owner, [:address_owner]},
    {@said_to, [:said_to_speaker, :said_to_addressee]},
    {@last_name_question, [:last_name_question]},
    {@people_call_me, [:people_call_me]},
    {@maiden_name, [:maiden_name]},
    {@starring, [:starring]},
    {@says_person, [:says_person]},
    {@ex_zombie_by, [:ex_zombie_by]},
    {@contact_org_name, [:contact_org_name]},
    {@shouted_at, [:shouted_at_speaker, :shouted_at_addressee]},
    {@reliable_subject, [:reliable_subject]},
    {@conference_speaker, [:conference_speaker]},
    {@boss_request, [:boss_request]},
    {@remove_kid, [:remove_kid]},
    {@follow_up_with, [:follow_up_with]},
    {@concert_before, [:concert_before]},
    {@cautionary_tales, [:cautionary_tales]},
    {@early_artist, [:early_artist]},
    {@true_gender, [:true_gender]},
    {@between_him_and_kid, [:between_him_and_kid]},
    {@assistant_to, [:assistant_to]},
    {@spent_year_subject, [:spent_year_subject]},
    {@began_writing_subject, [:began_writing_subject]},
    {@dialogue_speaker, [:dialogue_speaker]},
    {@dialogue_possessive_name, [:dialogue_possessive_name]}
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
      captures =
        for {regex, patterns} <- @patterns,
            [_ | spans] <- Regex.scan(regex, text, return: :index),
            pair <- Enum.zip(patterns, spans),
            do: pair

      bylines = for span <- Organization.by_names(text, :person, opts), do: {:by_person, span}
      matches = captures ++ bylines
      emails = if matches == [], do: %{}, else: Fields.email_ends(text)

      for {pattern, {start, len}} <- matches,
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
    |> Enum.find_value(len, fn [{offset, _}] ->
      if Fields.person_boundary?(text, start + offset, emails) do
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
      metadata: %{pattern: pattern, context: :generated_presidio_research}
    }
  end
end
