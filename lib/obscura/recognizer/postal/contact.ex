defmodule Obscura.Recognizer.Postal.Contact do
  @moduledoc false

  # The legacy contact block also ends at a numbered list or table row.
  # Only release known line-initial labels. Arbitrary bold text can be PII.
  @known_label ~r"""
  \A
  (?:
    (?:full\h+)?name|(?:e-?mail|shipping|billing|mailing|street)\h+address|address
    |city|state|zip(?:\h+code)?|country|phone|mobile|fax|e-?mail|company|organization
    |(?:employee|customer|patient|account|order|report)\h+(?:id|number)
    |dob|ssn|date(?:\h+of\h+(?:birth|service))?
    |(?:contact|personal|respondent)\h+(?:information|details)
    |description|purpose|scope|responsibilities|instructions|questions|preconditions
    |(?:test\h+)?steps(?:\h+to\h+reproduce)?
  )\z
  """iux

  # A field can emphasize its label or the entire line. A heading on
  # its own can also introduce a value on the following line.
  @field ~r"""
  (?:^|\r?\n)\h*(?:[-*+]\h+)?\*\*
  ([a-z][a-z -]{0,47})
  (?:
    (?::\*\*|\*\*:)(?=\h|\r?$)\h*
    | :\h+([^*\r\n]+)\*\*\h*(?=\r?$)
  )
  (?:\r?\n)?
  """imux

  # Keep all gaps and every unverified value covered. The caller treats
  # these as mixed fields, never as new evidence for a street reader.
  def protected_ranges(value) do
    {cursor, ranges} =
      Regex.scan(@field, value, return: :index)
      |> Enum.reduce({0, []}, fn [{pos, len}, {key, size} | contents], {cursor, acc} ->
        acc = keep(acc, cursor, pos)
        label = binary_part(value, key, size)
        acc = if Regex.match?(@known_label, label), do: acc, else: keep(acc, key, key + size)
        acc = Enum.reduce(contents, acc, fn {i, n}, ranges -> keep(ranges, i, i + n) end)
        {pos + len, acc}
      end)

    ranges |> keep(cursor, byte_size(value)) |> Enum.reverse()
  end

  defp keep(ranges, first, last) when first < last, do: [{first, last} | ranges]
  defp keep(ranges, _, _), do: ranges
end
