defmodule Obscura.Recognizer.Fields do
  @moduledoc false
  alias Obscura.Recognizer.Postal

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

  # Only split predictions crossing a delimiter with independent
  # evidence for a precise location. A model-only match stays intact.
  @boundary ~r/[#{Postal.separators()},\r\n]/u
  def split_mixed(results, text) do
    locations =
      for %{recognizer: :location, metadata: %{pattern: :location_field}} = r <- results, do: r

    Enum.split_with(results, fn
      %{recognizer: :ner} = model -> Enum.any?(locations, &crosses?(model, &1, text))
      _ -> false
    end)
  end

  defp crosses?(model, field, text) do
    model.byte_start < field.byte_end and model.byte_end > field.byte_start and
      Regex.match?(
        @boundary,
        binary_part(text, model.byte_start, model.byte_end - model.byte_start)
      )
  end

  # A model may label a whole composite range as one of its components.
  # Prefer the precise built-in match only with evidence for BOTH fields.
  # The composite detection still covers every byte of the model match.
  def normalize(results, text) do
    by_start = Enum.group_by(results, & &1.byte_start)

    Enum.reject(results, fn
      %{recognizer: :ner} = model ->
        peers = Map.fetch!(by_start, model.byte_start)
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
