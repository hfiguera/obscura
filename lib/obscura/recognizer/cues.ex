defmodule Obscura.Recognizer.Cues do
  @moduledoc false

  # Literal cues select rules. Run each selected rule once in declaration
  # order. Boolean gates handle unconditional rules and common punctuation
  # without visiting every comma or newline in long documents.
  def run(module, text, rules) do
    words = for {word, _} <- rules, is_binary(word), do: word
    {pattern, prefixes} = compiled(module, words)
    found = find(text, pattern, prefixes, %{})

    Enum.flat_map(rules, fn {cue, scan} ->
      if cue == true or is_map_key(found, cue), do: scan.(), else: []
    end)
  end

  def any?(module, text, words) do
    {pattern, _prefixes} = compiled(module, words)
    :binary.match(text, pattern) != :nomatch
  end

  # Advance one byte to preserve overlapping cues. At a shared start the
  # longest literal wins, so also retain any shorter rule prefixes.
  defp find(text, pattern, prefixes, found) do
    case :binary.match(text, pattern) do
      :nomatch ->
        found

      {start, size} ->
        hit = binary_part(text, start, size)
        rest = binary_part(text, start + 1, byte_size(text) - start - 1)
        find(rest, pattern, prefixes, Map.merge(found, Map.fetch!(prefixes, hit)))
    end
  end

  # Cache only the built-in literals, never caller text or closures.
  defp compiled(module, words) do
    key = {__MODULE__, module}

    case :persistent_term.get(key, nil) do
      {^words, plan} ->
        plan

      _ ->
        plan = compile(Enum.uniq(words))
        :persistent_term.put(key, {words, plan})
        plan
    end
  end

  defp compile(literals) do
    prefixes =
      for hit <- literals, into: %{} do
        matches =
          for word <- literals, String.starts_with?(hit, word), into: %{}, do: {word, true}

        {hit, matches}
      end

    {:binary.compile_pattern(literals), prefixes}
  end
end
