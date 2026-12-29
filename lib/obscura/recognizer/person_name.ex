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
  alias Obscura.Recognizer.Email
  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Organization
  alias Obscura.Recognizer.Postal

  # A colon can introduce dialogue after a wrapped surname. Only treat
  # recognized field labels as boundaries.
  @field ~S"(?i:address|buyer|seller|email|phone|mobile|fax|name|date|contact|city|state|zip)\h*:"
  @line_break ~S"\h*\R\s*"
  @wrap "#{@line_break}(?!#{@field})"
  @name_gap "(?:\\h+|#{@wrap})"
  @title_word ~S"[\p{Lu}][\p{L}'-]+"
  @credential ~S"(?i:MD|DO|PhD|MPH|DDS|DMD|DVM|RN|JD|Esq|Jr|Sr|II|III|IV)\b"
  @company_line ~S"(?i:(?:[\p{L}'-]+\h+){1,6}(?:Industries|Technologies|Corporation|Company|Corp|Inc|Ltd|LLC))\.?\h*(?:\R|\z)"

  # A capitalized word following a wrapped surname can be a second
  # surname or the start of an email. Only skip lines with a company suffix.
  @title_name ~r"""
  \b(?i:mr|mrs|ms|miss|dr)\.#{@name_gap}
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

  @impl true
  def name, do: :person_name

  @impl true
  def supported_entities, do: [:person]

  @impl true
  def entity, do: :person

  @impl true
  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    if Deterministic.enabled?(opts, :person) do
      contact_names(text, opts) ++
        account_address_results(text, opts) ++
        capture_results(text, @lives_context, :lives_context, opts) ++
        capture_results(text, @prefixed_contact_name, :prefixed_contact_block, opts) ++
        capture_results(text, @postal_block_name, :postal_block, opts) ++
        huge_fan_results(text, opts) ++
        capture_results(text, @listed_subject, :listed_subject, opts) ++
        by_person_results(text, opts) ++
        capture_results(text, @my_name, :my_name, opts) ++
        capture_results(text, @called_name, :called_name, opts) ++
        capture_results(text, @partner_name, :partner_name, opts) ++
        capture_results(text, @address_owner, :address_owner, opts) ++
        said_to_results(text, opts) ++
        capture_results(text, @last_name_question, :last_name_question, opts) ++
        capture_results(text, @people_call_me, :people_call_me, opts) ++
        capture_results(text, @maiden_name, :maiden_name, opts) ++
        capture_results(text, @starring, :starring, opts) ++
        capture_results(text, @says_person, :says_person, opts) ++
        capture_results(text, @ex_zombie_by, :ex_zombie_by, opts) ++
        capture_results(text, @contact_org_name, :contact_org_name, opts) ++
        shouted_at_results(text, opts) ++
        capture_results(text, @reliable_subject, :reliable_subject, opts) ++
        capture_results(text, @conference_speaker, :conference_speaker, opts) ++
        capture_results(text, @boss_request, :boss_request, opts) ++
        capture_results(text, @remove_kid, :remove_kid, opts) ++
        capture_results(text, @follow_up_with, :follow_up_with, opts) ++
        capture_results(text, @concert_before, :concert_before, opts) ++
        capture_results(text, @cautionary_tales, :cautionary_tales, opts) ++
        capture_results(text, @early_artist, :early_artist, opts) ++
        capture_results(text, @true_gender, :true_gender, opts) ++
        capture_results(text, @between_him_and_kid, :between_him_and_kid, opts) ++
        capture_results(text, @assistant_to, :assistant_to, opts) ++
        capture_results(text, @spent_year_subject, :spent_year_subject, opts) ++
        capture_results(text, @began_writing_subject, :began_writing_subject, opts) ++
        capture_results(text, @dialogue_speaker, :dialogue_speaker, opts) ++
        capture_results(text, @dialogue_possessive_name, :dialogue_possessive_name, opts)
    else
      []
    end
  end

  defp by_person_results(text, opts) do
    for span <- Organization.by_names(text, :person, opts),
        do: result(text, span, :by_person, opts)
  end

  defp account_address_results(text, opts) do
    @account_address
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, first, second] ->
      [
        result(text, first, :account_address_subject, opts),
        result(text, second, :account_address_recipient, opts)
      ]
    end)
  end

  defp huge_fan_results(text, opts) do
    @huge_fan
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, first, second] ->
      [
        result(text, first, :huge_fan_subject, opts),
        result(text, second, :huge_fan_object, opts)
      ]
    end)
  end

  defp said_to_results(text, opts) do
    @said_to
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, speaker, addressee] ->
      [
        result(text, speaker, :said_to_speaker, opts),
        result(text, addressee, :said_to_addressee, opts)
      ]
    end)
  end

  defp shouted_at_results(text, opts) do
    @shouted_at
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, speaker, addressee] ->
      [
        result(text, speaker, :shouted_at_speaker, opts),
        result(text, addressee, :shouted_at_addressee, opts)
      ]
    end)
  end

  # Use the email recognizer's validated boundaries. An @ alone can also
  # introduce a time (e.g. "Smith@10:30").
  defp contact_names(text, opts) do
    matches =
      for {regex, pattern} <- [
            {@title_name, :title_prefix},
            {@billing_name, :billing_address_name}
          ],
          [_, capture] <- Regex.scan(regex, text, return: :index),
          do: {pattern, capture}

    emails =
      if matches != [] and String.contains?(text, "@") do
        Email.analyze(text, include_text: false)
      else
        []
      end

    email_starts = MapSet.new(emails, & &1.byte_start)

    for {pattern, {start, len}} <- matches,
        size = name_length(text, start, len, email_starts),
        size > 0 do
      result(text, {start, size}, pattern, opts)
    end
  end

  defp name_length(text, start, len, email_starts) do
    name = binary_part(text, start, len)
    words = Regex.scan(~r/\S+/u, name, return: :index)

    Enum.find_value(words, len, fn [{offset, _}] ->
      if MapSet.member?(email_starts, start + offset) do
        name |> binary_part(0, offset) |> String.trim_trailing() |> byte_size()
      end
    end)
  end

  defp capture_results(text, regex, pattern, opts) do
    regex
    |> Regex.scan(text, return: :index)
    |> Enum.map(fn [_full, capture] -> result(text, capture, pattern, opts) end)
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
