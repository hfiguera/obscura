defmodule Obscura.Recognizer.Fields do
  @moduledoc false
  alias Obscura.Internal.CoverageSpan
  alias Obscura.Recognizer.Email
  alias Obscura.Recognizer.Postal

  @contact ~S"""
  (?i:
    (?:phone|mobile|fax|tel|telephone|office|contact)(?:\h+(?:number|phone|email))?
    | e-?mail(?:\h+address)?
    | address|buyer|seller|name|date|city|state|zip|company|organization|department|website
  )\h*[:=：]
  """

  @extra ~S"""
  (?i:
      (?:first|last|full)\h+name|(?:account|user)\h+(?:id|number)|(?:api|secret)\h+key|date\h+of\h+birth
    | dob|ssn|password|passcode|passport|pin|username|credentials
  )\h*[:=：]
  """
  @field "(?:#{@contact}|#{@extra})"
  @label ~r/\A#{@field}/ux
  @honorific ~r/\A#{Obscura.Recognizer.Title.honorific_pattern()}\s+\z/iu
  # A pair of capitalized label words after a complete name can also
  # introduce a field. Keep this out of the unconditional field grammar
  # so that "Alex Bank Smith:" remains a possible speaker.
  @compound "\\p{Lu}[\\p{L}\\p{M}-]*\\h+(?!#{@field})\\p{Lu}[\\p{L}\\p{M}-]*\\h*[:=：]"
  @compound_label ~r/\A#{@compound}/ux
  @person_gap ~r/\A(?:\h*\R\s*|\h+)(?:(?:(#{@contact})|(#{@extra}|#{@compound}))\h*)?/ux

  def person_field_pattern, do: @field

  def email_ends(text, opts) do
    if String.contains?(text, "@") do
      options = Keyword.put(opts, :include_text, false)
      Map.new(Email.analyze(text, options), &{&1.byte_start, &1.byte_end})
    else
      %{}
    end
  end

  def person_boundary?(text, start, emails, complete \\ false) do
    Map.has_key?(emails, start) or person_label?(text, start, complete)
  end

  def person_label?(text, start, complete \\ false) do
    tail = binary_part(text, start, byte_size(text) - start)
    Regex.match?(@label, tail) or (complete and Regex.match?(@compound_label, tail))
  end

  # Resolve before entity filtering and conflict resolution. A model may
  # extend just into a label, across the entire email, or predict the local
  # part as a separate person even when only people were requested.
  def isolate_person_fields(results, text, options) do
    if Enum.any?(results, &match?(%{recognizer: :ner, entity: :person}, &1)) do
      names =
        for %{recognizer: :person_name, entity: :person, coverage: []} = name <- results,
            do: name

      separate_fields(results, text, names, options)
    else
      results
    end
  end

  defp separate_fields(results, _, [], _), do: results

  defp separate_fields(results, text, names, options) do
    emails =
      email_ends(text, profile: options.profile, requested_profile: options.requested_profile)

    boundaries =
      for name <- names,
          tail = binary_part(text, name.byte_end, byte_size(text) - name.byte_end),
          [{0, gap} | label] <- [Regex.run(@person_gap, tail, return: :index)],
          start = name.byte_end + gap,
          email_end = Map.get(emails, start, start),
          label != [] or email_end > start,
          do: {name, email_end, email_end > start or contact_label?(label)}

    Enum.flat_map(results, fn
      %{recognizer: :ner, entity: :person} = model -> isolate_person(model, boundaries, text)
      other -> [other]
    end)
  end

  # The first capture is the contact field, the second is a form label.
  defp contact_label?([{offset, _} | _]), do: offset >= 0
  defp contact_label?([]), do: false

  # Contact records separate a verified title from the name. A generic
  # form label only bounds the right edge. It cannot establish ownership
  # of a prefix when the prediction already ends before the label.
  defp isolate_person(model, boundaries, text) do
    case Enum.find(boundaries, fn {name, stop, contact?} ->
           model.byte_start < stop and
             (model.byte_end > name.byte_end or (contact? and includes_title?(model, name, text)))
         end) do
      nil -> [model]
      {name, stop, _} -> separate_person(model, name, stop, text)
    end
  end

  defp includes_title?(model, %{metadata: %{pattern: :title_prefix}} = name, text)
       when model.byte_start < name.byte_start and model.byte_end >= name.byte_end do
    prefix = binary_part(text, model.byte_start, name.byte_start - model.byte_start)
    Regex.match?(@honorific, prefix)
  end

  defp includes_title?(_, _, _), do: false

  defp separate_person(model, name, stop, text) do
    cond do
      model.byte_end > stop or
          (model.byte_start < name.byte_start and not includes_title?(model, name, text)) ->
        # The extra text has no verified owner. Keep its coverage but never
        # pass the combined value to a reader or reversible operator.
        [protect_mixed(model)]

      model.byte_start >= name.byte_end ->
        []

      true ->
        # Keep the score for callers whose threshold excludes the rule.
        first = max(model.byte_start, name.byte_start)
        last = name.byte_end
        value = if model.text, do: binary_part(text, first, last - first)
        [%{model | byte_start: first, start: first, byte_end: last, end: last, text: value}]
    end
  end

  def attach(result, field) do
    ranges = Enum.map(field.coverage, fn {a, b} -> CoverageSpan.new(a, b) end)
    result = %{result | coverage: ranges ++ Map.get(field, :continuation, [])}
    if field[:mixed], do: put_in(result.metadata[:mixed_field], true), else: result
  end

  # Describe the actual field separately from its fallback coverage.
  # Supplied metadata must never grant access to additional source bytes.
  def describe(%{entity: :street_address} = span, text) do
    {stop, label} = Postal.parts(text, span)
    if stop > span.byte_start, do: {stop, :location, label}, else: {span.byte_end, nil, nil}
  end

  def describe(%{entity: entity} = span, _) when entity in [:email, :url],
    do: {span.byte_end, :domain, nil}

  def describe(span, _), do: {span.byte_end, nil, nil}

  # Require evidence adjacent to the location itself. Punctuation earlier
  # in a unit (e.g. "Fl. 2," or "Unit: 4,") cannot authorize a raw reader.
  @location_boundary ~r/\b(?:(?:where|birthplace|hometown|destination|country)\h*[:=-]|(?:grew up in|born in|shipping to|destination is|moved here from|returned to))\s*\z/iu

  def separate_field?(text, stop, start) when start > stop do
    Regex.match?(@location_boundary, binary_part(text, stop, start - stop))
  end

  def separate_field?(_, _, _), do: false

  # Record evidence before conflict resolution can discard the precise
  # detection. A mixed location prediction adds coverage to the known
  # field. A different entity must still honor explicit deletion.
  def mark_mixed(results, text) do
    fields =
      for %{recognizer: source, metadata: %{pattern: pattern}} = r <- results,
          source in [:location, :person_name],
          pattern == :location_field or r.coverage != [],
          do: r

    if fields == [] do
      results
    else
      Enum.map(results, &mark_mixed(&1, fields, text))
    end
  end

  defp mark_mixed(%{recognizer: :ner} = model, fields, text) do
    case Enum.find(fields, &crosses?(model, &1, text)) do
      nil ->
        model

      field ->
        model = put_in(model.metadata[:mixed_owner], field.entity)
        protect_mixed(model)
    end
  end

  defp mark_mixed(result, _, _), do: result

  defp protect_mixed(model) do
    model = put_in(model.metadata[:mixed_field], true)
    range = CoverageSpan.new(model.byte_start, model.byte_end)
    %{model | coverage: [range | model.coverage]}
  end

  def mixed?(%{recognizer: source, metadata: %{mixed_field: true}})
      when source in [:ner, :location, :address, :person_name], do: true

  def mixed?(_), do: false

  defp crosses?(model, %{entity: :person} = field, _) do
    model.entity == :person and Enum.any?(field.coverage, &Obscura.Conflict.overlaps?(model, &1))
  end

  defp crosses?(model, field, text) do
    # A model can also predict the postal suffix alone as a location.
    # A coverage request on that suffix grants no location reader access.
    (model.entity == :location and
       (Enum.any?(field.coverage, &Obscura.Conflict.overlaps?(model, &1)) or
          Postal.adjacent_identifier?(text, field.byte_end, model))) or
      (model.byte_start < field.byte_end and model.byte_end > field.byte_start and
         Postal.boundary?(binary_part(text, model.byte_start, model.byte_end - model.byte_start)))
  end

  # A model may label a whole composite range as one of its components.
  # Prefer the precise built-in match only with evidence for BOTH fields.
  # The composite detection still covers every byte of the model match.
  def normalize(results, text) do
    by_start = Enum.group_by(results, & &1.byte_start)

    Enum.reject(results, fn
      %{recognizer: :ner} = model ->
        peers = Map.fetch!(by_start, model.byte_start)

        (mixed?(model) and model.metadata[:mixed_owner] == model.entity) or
          partial_locality?(model, by_start) or
          Enum.any?(peers, &composite?(&1, model, results, text))

      _ ->
        false
    end)
  end

  # Prefer an independently matched multiword location to a form expanded
  # from just its first word. CoverageSpan.retain keeps the rest protected.
  defp partial_locality?(%{entity: :location, metadata: %{reader_span: {a, b}}} = model, by_start) do
    Enum.any?(Map.get(by_start, a, []), fn peer ->
      peer.recognizer == :location and peer.byte_end > b and peer.byte_end <= model.byte_end
    end)
  end

  defp partial_locality?(_, _), do: false

  defp composite?(%{recognizer: :address} = span, model, results, text) do
    {stop, component, _} = describe(span, text)

    component == model.entity and stop < span.byte_end and
      Enum.any?(results, fn child ->
        child.recognizer == component and child.entity == component and
          child.byte_start >= stop and child.byte_end <= model.byte_end and
          (span.byte_end == model.byte_end or
             (span.byte_end == child.byte_start and child.byte_end == model.byte_end))
      end)
  end

  defp composite?(_, _, _, _), do: false
end
