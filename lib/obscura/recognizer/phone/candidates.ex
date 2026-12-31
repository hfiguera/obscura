defmodule Obscura.Recognizer.Phone.Candidates do
  @moduledoc false

  alias Obscura.Recognizer.Phone.Formats
  alias Obscura.Recognizer.Phone.Hybrid

  # Each lookahead captures independently. An alternation would hide a
  # shorter valid phone when a longer candidate fails validation. Consume
  # just the first character to keep matches starting inside another rule.
  def compile(patterns, mode) do
    formats = [complete_phone: Formats.complete(true), local_phone: Formats.national(true)]

    rules =
      case mode do
        :deterministic -> formats
        :hybrid -> [{:regional_phone, Hybrid.candidate()} | formats]
      end

    extended = Enum.map(rules, fn {_, re} -> "(?=((?ix:#{Regex.source(re)})))?+" end)

    legacy =
      Enum.map(patterns, fn {_key, re} ->
        # Retain the ASCII semantics of the original non-Unicode patterns.
        source =
          Regex.source(re)
          |> String.replace(~S"\d", "[0-9]")
          |> String.replace(~S"\s", "[\\x09-\\x0d ]")

        "(?=(#{source}))?+"
      end)

    # Every rule starts outside an ASCII digit run and requires at least
    # five more phone characters. Avoid captures for isolated punctuation.
    source =
      IO.iodata_to_binary([
        "(?=[+0-9(][0-9().\\x09-\\x0d -]{5})(?<![0-9])",
        extended,
        legacy,
        "[+0-9(]"
      ])

    names = Keyword.keys(rules) ++ Keyword.keys(patterns)
    order = Keyword.keys(patterns) ++ Keyword.keys(formats)
    {Regex.compile!(source, "u"), names, order}
  end

  def scan(text, {regex, names, order}) do
    hits =
      Regex.scan(regex, text, return: :index)
      |> Enum.reduce(%{}, fn [_ | captures], acc -> collect(captures, names, acc) end)

    # Materialize only the groups that matched, in the original priority order.
    groups = for key <- order, indices = Map.get(hits, key), do: {key, Enum.reverse(indices)}
    {groups, Enum.reverse(Map.get(hits, :regional_phone, []))}
  end

  defp collect([], _, acc), do: acc

  # Only the regional rule captures both the full span and its main number.
  defp collect([full, main | rest], [:regional_phone | keys], acc),
    do: collect(rest, keys, put(acc, :regional_phone, full, [main]))

  defp collect([span | rest], [key | keys], acc), do: collect(rest, keys, put(acc, key, span, []))

  defp put(acc, _, {-1, _}, _), do: acc

  # Regex.scan/3 is non-overlapping per pattern, even for rejected hits.
  defp put(acc, key, {start, _} = span, extra) do
    case Map.get(acc, key, []) do
      [[{previous, size} | _] | _] when previous + size > start -> acc
      hits -> Map.put(acc, key, [[span | extra] | hits])
    end
  end
end
