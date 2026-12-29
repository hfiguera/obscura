defmodule Obscura.Recognizer.Phone.Formats do
  @moduledoc false

  # Match complete groups, including optional national trunk notation. A
  # free-form run of digits and whitespace could consume the next field.
  @international ~S"""
  (?:\+[1-9][0-9]{7,14}
    | (?:\+|00)[1-9](?:
      [0-9]{1,2}[ ]\(0\)[0-9]{2}[ ][0-9]{4}[ ][0-9]{4}
    | [0-9]{1,2}[ ][0-9](?:[ ][0-9]{2}){4}
    | [0-9]{0,2}[ .-]?\([0-9]{1,3}\)[ ]?
      (?:[0-9]{1,3}[ ][0-9]{3}[ ][0-9]{3}[ ][0-9]{2}
        |[0-9]{2}[ ][0-9]{3}[ ][0-9]{2}[ ][0-9]{2}
        |[0-9]{3}[ ][0-9]{3}[ ][0-9]{2}
        |[0-9]{3,4}[ .-][0-9]{4})
    | [0-9]{0,2}[ .-][0-9]{3}[ .-][0-9]{3}[ .-][0-9]{4}
    | [0-9]{1,2}[ ][0-9]{2}[ ](?:[0-9]{4,5}[ ][0-9]{4}|[0-9]{7,8})
    | [0-9]{0,2}[ ][0-9]{9,10}
    | [0-9]{5}[ ][0-9]{3}[ ][0-9]{3}
  ))
  """

  @north_american ~S"(?:\([0-9]{3}\)[ ]?|[0-9]{3}[ .-])[0-9]{3}[ .-][0-9]{4}"
  @extension ~S"[ \t]*(?:ext\.?|extension|x)[ \t]*[0-9]{1,7}"
  @local ~S"""
  (?:
    [0-9]{3}[ .-][0-9]{4}
    | [0-9]{2}[ ][0-9]{6}
    | (?:[0-9]{2}[ ][0-9]{3}|[0-9]{3}[ ][0-9]{2,3})[ ][0-9]{3}
    | [0-9]{3}[ -][0-9]{4}[ -][0-9]{4}
    | [0-9]{4}[ ][0-9]{4}
    | [0-9]{3,4}[ -][0-9]{7}
    | [0-9]{4,5}[ ][0-9]{2,3}[ ][0-9]{2}[ ][0-9]{2}
    | [0-9]{5}[ ][0-9]{3}[ ][0-9]{3}
    | [0-9]{2}(?:\.[0-9]{2}){4}
    | \([0-9]{3}\)[ ]?(?:[0-9]{3}-[0-9]{4}|[0-9]{4}-[0-9]{3})
  )
  """

  @label ~S"(?:phone|mobile|cell(?:phone)?|telephone|tel|fax|office|desk)"

  # Only look for phone cues around a possible number. Starting the scan
  # at a word boundary would also check every word of unrelated prose.
  @complete ~r"""
  (?<![\w+])
  (?:#{@international}(?:#{@extension})?|#{@north_american}#{@extension})
  (?!\w|[.:-][0-9]|[ ][0-9])
  """iux

  @national ~r"""
  (?<![\w+.-])
  (?:#{@local}|[0-9]{7}|00[1-9][0-9]{7,14})(?:#{@extension})?
  (?!\w|[.:-][0-9]|[ ][0-9])
  """iux

  @cue ~r"""
  \b(?:
    #{@label}(?:[ ]+number)?(?:[ ]+is)?
    | call(?:[ ]+me)?(?:[ ]+(?:at|on))?
    | answering[ ]+at | messages?[ ]+to
  )\b[ \t]*(?:[:=][ \t]*(?:\r?\n[ \t]*)?)?\z
  """iux

  def complete, do: @complete
  def national, do: @national

  def without_extension(value), do: String.replace(value, ~r/#{@extension}\z/i, "")

  # Bound repeated context checks in long documents. A byte window can
  # cut a UTF-8 codepoint at its outer edge, never at the phone boundary.
  @window 64
  def context?(text, result) do
    start = max(0, result.byte_start - @window)
    size = min(@window, byte_size(text) - result.byte_end)
    before = text |> binary_part(start, result.byte_start - start) |> String.replace_invalid()
    rest = text |> binary_part(result.byte_end, size) |> String.replace_invalid()

    Regex.match?(@cue, before) or
      (Regex.match?(~r/\A[ -]#{@label}\b(?![ \t]*[:=])/iu, rest) and
         Regex.match?(~r/(?:\A|[\r\n,;|])[ \t]*\z/, before))
  end
end
