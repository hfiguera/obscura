defmodule Obscura.Recognizer.Postal.Components do
  @moduledoc false

  alias Obscura.Internal.CoverageSpan
  alias Obscura.NLP.Artifacts
  alias Obscura.Recognizer.Postal.Street

  @number ~S"[0-9]{1,6}"

  # Reject field labels and clock times such as "at 10 AM Dr. Smith".
  @non_name ~S"(?i:am|pm|id|ssn|dob|order|account|invoice|customer|reference|ref|phone|mobile|email|pin|otp|password|passcode|token|ticket|passport|card|name|contact|code)"
  @word "(?!#{@non_name}\\b)" <> ~S"\p{Lu}[\p{L}\p{M}'’-]{0,39}\.?"
  @ordinal ~S"[0-9]{1,4}(?i:st|nd|rd|th)"
  @suffix "(?i:#{Street.suffix()}|place|pl|parkway|pkwy|terrace|ter|circle|cir|trail|trl|highway|hwy)"
  @street "(?:#{@word}|#{@ordinal})(?:\\h{1,4}(?:#{@word}|#{@ordinal})){0,4}?\\h{1,4}#{@suffix}\\b"
  @unit ~S"(?i:apt|apartment|suite|ste|unit|floor|room)\.?\h{1,4}\#?(?:[A-Za-z][0-9]{1,6}|[0-9]{1,6}[A-Za-z]?)"
  @states ~w(AK AL AR AZ CA CO CT DC DE FL GA HI IA ID IL IN KS KY LA MA MD ME MI MN MO MS MT
             NC ND NE NH NJ NM NV NY OH OK OR PA PR RI SC SD TN TX UT VA VT WA WI WV WY)
  @state "(?:#{Enum.join(@states, "|")})"
  @zip ~S"[0-9]{5}(?:-[0-9]{4})?"
  @end_value ~S"(?![\p{L}\p{M}\d_@-]|\.\w)"
  @name "#{@word}(?:\\h{1,4}#{@word}){0,4}"
  @indent ~S"\h{0,16}(?:>\h{0,8})?"
  @next "\\h{0,8}\\R#{@indent}"

  # Each capture is an independent source range. Locality names, quote
  # markers and separators never expand a street operator's input.
  @inline ~r"""
  (?:^#{@indent}|\b(?i:at|to|from)\h{1,8}
    |\b(?i:address)\*{0,2}\h{0,16}(?:[:=：|]\*{0,2}|(?i:is)\b)\h{0,16})
  (#{@number}\h{1,4}#{@street}(?:\h(?:NW|NE|SW|SE|N|S|E|W)\b)?)#{@end_value}
  \.?(?:(?:,?\h{1,8}|,|#{@next})(#{@unit})#{@end_value})?
  (?:(?:,\h{0,8}|#{@next})#{@name},\h{0,8}#{@state}\h{1,4}(#{@zip})#{@end_value})?
  """mux

  # A unit line and closing locality/postcode provide extra evidence for
  # numbered streets and names without a conventional street suffix.
  @block ~r"""
  ^#{@indent}(#{@number})\h{1,4}
  (#{@street}|(?:[0-9]{1,5}\h{1,4})?#{@name}(?:\h{1,4}[0-9]{1,5})?)
  #{@next}(#{@unit})#{@next}
  #{@name}(?:,\h{0,4}#{@state}\h{1,4}|#{@next}#{@name}\h{1,4}|\h{1,4})(#{@zip})\h{0,8}(?=\R|\z)
  """mux

  @postal_box ~r"""
  \b(P\.?\h{0,2}O\.?\h{1,4}BOX\h{1,4}#{@number}
    |(?:PSC|UNIT|CMR)\h{1,4}#{@number},?\h{1,4}BOX\h{1,4}#{@number}
     \R\h{0,16}(?:APO|FPO|DPO)\h{1,4}(?:AA|AE|AP)\h{1,4}#{@zip}
  )#{@end_value}
  """iux
  @zip_code ~r/\bzip\h{1,4}code\h{0,8}(?:[:=]|is\b)\h{0,8}(#{@zip})#{@end_value}/iu

  # Every street starts with a house number followed by a capitalized
  # word or another number. The remaining forms require "box" or "ZIP".
  # Skip the full scans on ordinary prose and standalone identifiers.
  @candidate ~r/[0-9]\h{1,4}[\p{Lu}0-9]|(?i:box|zip)/u

  # A model can supply a street name without a familiar suffix. Require
  # a number and unit or locality on the same line, outside the exact model span.
  @house ~r/(?:\A|[\s:=(])\*{0,2}#{@number}[ \t]{1,4}\z/
  @identifier ~r/\b#{@non_name}[ \t]{0,8}[:=#]?[ \t]{0,8}\*{0,2}#{@number}[ \t]{1,4}\z/
  @model_name ~r/\A#{@name}\z/u
  @postal_tail ~r"""
  \G,\h{0,4}(?:
    #{@unit}|#{@zip}\h{1,4}#{@name}
    |#{@name}(?:,?\h{1,4}#{@state})?(?:\h{1,4}#{@zip}|(?=\h{0,8}(?:\z|[,;|.!?*"\x27\p{Pe}\p{Pf}])))
  )#{@end_value}
  """ux

  def location_context?(text, %{byte_start: first, byte_end: last}, options) do
    # The prefix expressions are byte-based so a bounded slice may safely
    # start within a UTF-8 character. The name and locality use UTF-8 offsets.
    left = max(0, first - 48)
    prefix = binary_part(text, left, first - left)

    with true <- options.context_prefix_count > 0 and options.context_suffix_count > 0,
         true <- Regex.match?(@house, prefix) and not Regex.match?(@identifier, prefix),
         true <- Regex.match?(@model_name, binary_part(text, first, last - first)),
         [{^last, size}] <- Regex.run(@postal_tail, text, offset: last, return: :index) do
      tail = binary_part(text, last, size)
      length(Artifacts.build(tail).tokens) <= options.context_suffix_count
    else
      _ -> false
    end
  end

  def scan(text, existing) do
    if Regex.match?(@candidate, text), do: components(text, existing), else: []
  end

  defp components(text, existing) do
    blocks = captures(@block, text)
    buildings = MapSet.new(blocks, fn [{start, _} | _] -> start end)

    inline =
      Enum.reject(captures(@inline, text), fn [{start, _} | _] ->
        MapSet.member?(buildings, start)
      end)

    spans = List.flatten([blocks, inline, captures(@postal_box, text), captures(@zip_code, text)])
    fill_gaps(spans, existing)
  end

  defp captures(pattern, text) do
    Regex.scan(pattern, text, return: :index, capture: :all_but_first)
  end

  # Established records may include coverage-only bytes. A second match
  # inside them must never turn that protection into reader permissions.
  defp fill_gaps([], _), do: []

  defp fill_gaps(spans, existing) do
    protected = CoverageSpan.union(Enum.flat_map(existing, &[&1 | &1.coverage]))
    spans |> Enum.reject(&(&1 == {-1, 0})) |> Enum.sort() |> uncovered(protected)
  end

  defp uncovered([], _), do: []
  defp uncovered(spans, []), do: spans

  defp uncovered([{start, size} = span | rest] = spans, [field | fields] = existing) do
    cond do
      field.byte_end <= start -> uncovered(spans, fields)
      start + size <= field.byte_start -> [span | uncovered(rest, existing)]
      true -> uncovered(rest, existing)
    end
  end
end
