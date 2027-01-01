defmodule Obscura.Recognizer.PatternCapture do
  @moduledoc false

  alias Obscura.Context.Label

  def valid?(%{capture: name, regex: regex}) when is_binary(name) do
    Enum.count(Regex.names(regex), &(&1 == name)) == 1
  end

  def valid?(%{capture: index, regex: regex}) when is_integer(index) and index > 0 do
    index <= group_count(regex)
  end

  def valid?(%{capture: _}), do: false
  def valid?(_pattern), do: true

  # OTP 27–29 expose the capture count in the compiled pattern but not
  # through :re.inspect/2. Reject unknown layouts rather than treating an
  # invalid index as an optional group that never participates.
  defp group_count(regex) do
    case Regex.re_pattern(regex) do
      {:re_pattern, count, _, _, _} when is_integer(count) ->
        count

      {:re_exported_pattern, _, _, _, _} ->
        regex
        |> Regex.source()
        |> Regex.compile!(List.delete(Regex.opts(regex), :export))
        |> group_count()

      _ ->
        0
    end
  end

  def matches(pattern, text, nil) do
    capture = request(pattern)

    for row <- Regex.scan(pattern.regex, text, return: :index, capture: capture),
        span = select(row, text, capture),
        do: {span, nil}
  end

  def matches(pattern, text, labels) do
    capture = request(pattern)

    Label.scan(labels, fn offset ->
      case Regex.run(pattern.regex, text, offset: offset, return: :index, capture: capture) do
        [{^offset, size} | _] = row when size > 0 or capture != :first ->
          select(row, text, capture)

        _ ->
          nil
      end
    end)
  end

  defp request(%{capture: selector}), do: [0, selector]
  defp request(_pattern), do: :first

  defp select([whole], _text, :first), do: whole
  defp select([_whole, {_, 0}], _text, _capture), do: nil

  # Lookaround and \K can place a group outside the reported match. Check
  # ownership and UTF-8 before a validator can read any part of the input.
  defp select([{start, length}, {first, size} = span], text, _capture) do
    if first >= start and first + size <= start + length and
         String.valid?(binary_part(text, first, size)) do
      span
    else
      :invalid_capture
    end
  end
end
