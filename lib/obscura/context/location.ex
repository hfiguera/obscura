defmodule Obscura.Context.Location do
  @moduledoc false

  alias Obscura.AllowList
  alias Obscura.Recognizer.Postal.Components

  # Only confirm existing primary model spans under the built-in hybrid
  # policy. Evidence never raises a score or expands an operator's input.
  def enhance(
        %{
          recognizer: :ner,
          entity: :location,
          metadata: %{requires_context: true, context_required_label: label} = metadata
        } = result,
        text,
        %{profile: profile, context_match: :whole_word} = options
      )
      when profile in [:hybrid_ner_tner_conservative, :hybrid_ner_tner_jean_location_cascade] and
             label in ["LOC", "FAC"] and not is_map_key(metadata, :context_policy) do
    cond do
      Components.location_context?(text, result, options) -> confirm(result, :postal_layout)
      label == "FAC" -> transit(result, text, options)
      true -> result
    end
  end

  def enhance(result, _, _), do: result

  # A venue type alone can also name an organization. Require a locative
  # preposition immediately before a named public transport stop.
  @approach ~r/(?:\A|[\s(])(?i:at|near|from|to|outside|inside)[ \t]{1,4}(?:(?i:the)[ \t]{1,4})?\z/
  @station ~r"""
  \A(?:(?i:the)\h{1,4})?
  ((?!(?i:the)\b)(?:\p{Lu}[\p{L}\p{M}’'-]{0,39}\h{1,4}){1,5}
    (?:Bus|Rail|Railway|Train|Metro|Subway|Tram|Ferry)\h{1,4}(?:Station|Terminal|Stop))
  \z
  """ux
  @boundary ~r/\G\h{0,8}(?:\z|\R|[,;:!?)]|\.(?=\s|\z)|(?<=\h)\p{Ll})/u

  defp transit(%{byte_start: first, byte_end: last} = result, text, options) do
    left = max(0, first - 32)
    prefix = binary_part(text, left, first - left)
    value = binary_part(text, first, last - first)

    with [_, {skip, _}] <- Regex.run(@station, value, return: :index),
         [approach] <- Regex.run(@approach, prefix),
         true <- length(String.split(approach)) <= options.context_prefix_count,
         [_] <- Regex.run(@boundary, text, offset: last, return: :index),
         span = trim_article(result, first + skip, text),
         [_] <- AllowList.filter([span], options.allow_list, text) do
      confirm(span, :transit_layout)
    else
      _ -> result
    end
  end

  # A model may include the article. Recheck the allow list on the actual
  # operator span, since the analyzer already checked the original span.
  defp trim_article(result, first, text) do
    value = if result.text, do: binary_part(text, first, result.byte_end - first)
    %{result | start: first, byte_start: first, text: value}
  end

  defp confirm(result, source) do
    metadata = Map.merge(result.metadata, %{context_matched: true, context_source: source})
    %{result | metadata: metadata}
  end
end
