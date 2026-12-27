defmodule Obscura.Recognizer.Fields do
  @moduledoc false
  alias Obscura.Recognizer.Address

  # Describe the actual field separately from its fallback coverage.
  # Supplied metadata must never grant access to additional source bytes.
  def describe(%{entity: :street_address} = span, text) do
    stop = Address.postal_end(text, span)
    if stop > span.byte_start, do: {stop, :location}, else: {span.byte_end, nil}
  end

  def describe(%{entity: entity} = span, _) when entity in [:email, :url],
    do: {span.byte_end, :domain}

  def describe(span, _), do: {span.byte_end, nil}

  # A comma or a line break alone can still be part of a postal block.
  def separate_field?(text, stop, start) when start > stop do
    gap = binary_part(text, stop, start - stop)

    # The street pattern can consume the period ending the sentence.
    Regex.match?(~r/[|;:=]|[.!?]\s/u, gap) or
      (stop > 0 and :binary.at(text, stop - 1) == ?. and Regex.match?(~r/^\s+\p{L}[^,]*$/u, gap))
  end

  def separate_field?(_, _, _), do: false

  # A model may label a whole composite range as one of its components.
  # Prefer the precise built-in match only with evidence for BOTH fields.
  # The composite detection still covers every byte of the model match.
  def normalize(results, text) do
    by_range = Enum.group_by(results, &{&1.byte_start, &1.byte_end})

    Enum.reject(results, fn
      %{recognizer: :ner} = model ->
        peers = Map.fetch!(by_range, {model.byte_start, model.byte_end})
        Enum.any?(peers, &composite?(&1, model, results, text))

      _ ->
        false
    end)
  end

  defp composite?(%{recognizer: :address} = span, model, results, text) do
    {stop, component} = describe(span, text)

    component == model.entity and stop < span.byte_end and
      Enum.any?(results, fn child ->
        child.recognizer == component and child.entity == component and
          child.byte_start >= stop and child.byte_end <= span.byte_end
      end)
  end

  defp composite?(_, _, _, _), do: false
end
