defmodule Obscura.Recognizer.Fields do
  @moduledoc false
  alias Obscura.Internal.CoverageSpan
  alias Obscura.Recognizer.Postal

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
        model = put_in(model.metadata[:mixed_field], true)
        model = put_in(model.metadata[:mixed_owner], field.entity)
        range = CoverageSpan.new(model.byte_start, model.byte_end)
        %{model | coverage: [range | model.coverage]}
    end
  end

  defp mark_mixed(result, _, _), do: result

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
          Enum.any?(peers, &composite?(&1, model, results, text))

      _ ->
        false
    end)
  end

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
