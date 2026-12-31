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

  # Compile the extra formats into the same two scans. International
  # layouts require a plus sign. National ones still need a local cue.
  @extra_international ~S"""
    \+[1-9][0-9]{1,2}(?:
      [ .-][0-9][ .-][0-9]{4}[ .-][0-9]{4}
      | [ .-][0-9]{2}[ .-](?:[0-9]{6}|[0-9]{4,5}[-.][0-9]{4})
      | [ .-][0-9]{3}[ .-][0-9]{3}[ .-][0-9]{3}
      | [ .-][0-9]{4}[ .-][0-9]{6}
      | [ ]?\(0\)[ ]?(?:[0-9]{10}|[0-9]{3}[ ](?:[0-9]{7}|[0-9]{3}[ ][0-9]{4}))
    )
    | \+[1-9][0-9]{3,4}[ ](?:[0-9]{7}|[0-9]{3,4}[ ][0-9]{4})
  """
  @extra_local ~S"""
    [01][0-9]{10}
    | [0-9]{2}[ .-][0-9]{4}[ .-][0-9]{4}
    | [0-9]{4}[.-][0-9]{4}
    | [0-9]{4}[ .-][0-9]{3}[ .-][0-9]{3,4}
    | \([0-9]{2}\)[ ]?[0-9]{8}
    | \([0-9]{4}\)[ ]?(?:[0-9]{7}|[0-9]{3}[ ][0-9]{4})
  """

  @end_boundary ~S"(?!\w|[.:-][0-9]|[ ][0-9])"
  @complete ~r"""
  (?<![\w+])
  (?:#{@international}(?:#{@extension})?|#{@north_american}#{@extension})
  #{@end_boundary}
  """iux
  @extended_complete ~r"""
  #{Regex.source(@complete)}
  | (?<![\w+.-])(?:#{@extra_international})(?:#{@extension})?#{@end_boundary}
  """iux

  @national_number "(?:#{@local}|[0-9]{7}|00[1-9][0-9]{7,14})"
  @national ~r/(?<![\w+.-])#{@national_number}(?:#{@extension})?#{@end_boundary}/iux
  @extended_national ~r"""
  (?<![\w+.-])(?:#{@national_number}|1[ -]#{@north_american}|#{@extra_local})(?:#{@extension})?#{@end_boundary}
  """iux

  @cue ~r"""
  \b(?:
    #{@label}(?:[ ]+number)?(?:[ ]+is)?
    | call(?:[ ]+me)?(?:[ ]+(?:at|on))?
    | answering[ ]+at | messages?[ ]+to
  )\b[ \t]*(?:[:=][ \t]*(?:\r?\n[ \t]*)?)?\z
  """iux

  def complete(true), do: @extended_complete
  def complete(false), do: @complete
  def national(true), do: @extended_national
  def national(false), do: @national

  def sequential_digits?(digits) do
    digits in ~w(1234567 7654321 9876543 12345678 123456789 1234567890 98765432 987654321 9876543210)
  end

  @extension_end ~r/#{@extension}\z/i
  def without_extension(value), do: String.replace(value, @extension_end, "")

  # Bound repeated context checks in long documents. A byte window can
  # cut a UTF-8 codepoint at its outer edge, never at the phone boundary.
  @window 64
  @trailing_label ~r/\A[ -]#{@label}\b(?![ \t]*[:=])/iu
  def context?(text, result) do
    start = max(0, result.byte_start - @window)
    before = text |> binary_part(start, result.byte_start - start) |> String.replace_invalid()

    Regex.match?(@cue, before) or
      (Regex.match?(~r/(?:\A|[\r\n,;|])[ \t]*\z/, before) and
         trailing_label?(text, result.byte_end))
  end

  defp trailing_label?(text, stop) do
    size = min(@window, byte_size(text) - stop)
    rest = text |> binary_part(stop, size) |> String.replace_invalid()
    Regex.match?(@trailing_label, rest)
  end
end
