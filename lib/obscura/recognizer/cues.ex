defmodule Obscura.Recognizer.Cues do
  @moduledoc false

  # Compile the static rule tables together. The returned keys come from
  # the table, never from a sub-binary of the source document.
  def literals(tables) do
    words = for table <- tables, {word, _} <- table, is_binary(word), do: word
    Enum.uniq(words)
  end

  def select(module, text, words) do
    {pattern, prefixes} = compiled(module, words)
    find(text, pattern, prefixes, %{})
  end

  # One dispatch function per recognizer. Preserve declaration order and
  # run every rule selected by a repeated cue.
  def run(found, _, _) when map_size(found) == 0, do: []

  def run(found, rules, dispatch) do
    Enum.flat_map(rules, fn {cue, rule} ->
      if is_map_key(found, cue), do: dispatch.(rule), else: []
    end)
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
        plan = compile(words)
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
