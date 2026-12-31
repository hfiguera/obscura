defmodule Obscura.Recognizer.PersonName.Context do
  @moduledoc false

  # Nearest words first on both sides. Strong evidence can disambiguate
  # a surname. Weaker evidence requires corroboration from name shape or
  # the surrounding words. These are decisions, not model probabilities.
  @kin ~w(kid child son daughter brother sister mother father cousin nephew niece husband wife)
  @speech ~w(said says shouted yelled whispered replied asked told)
  @modal ~w(can could will would may should)
  @activities ~w(writing teaching studying working training performing singing speaking talking)
  @possessive ~w(my his her their our your)
  @relations ~w(assistant aide secretary advisor)
  @verbs ~w(given gave sent shared showed provided)
  @attributes ~w(gender age birthplace birthday surname)
  @punctuation [".", "!", "?", ";", ":", "：", "\"", "“", "”"]

  @events ~w(concert recital exhibition)
  @periods ~w(early late vintage classic)
  @traits ~w(reliable helpful kind friendly)
  @residence ~w(lives lived resides)

  # Skip tokenization when the document has no plausible context. These
  # are lexical cues only. The parser below owns the span and decision.
  @anchors @kin ++
             @speech ++
             @activities ++
             @relations ++
             @events ++
             @periods ++
             @traits ++
             @residence ++
             @attributes ++ @verbs ++ ~w(starring fan listed spent name call calls follow)
  @lexicon Map.new(@anchors ++ @modal ++ ~w(address by quoting from), &{&1, true})
  @longest_key @lexicon |> Map.keys() |> Enum.map(&byte_size/1) |> Enum.max()
  # Leave room for six name parts, seven context tokens and a boundary.
  @margin 14

  # Find cue terms cheaply before classifying the surrounding Unicode words.
  # The index also gives us safe window boundaries without scanning backwards.
  @word ~S"[\p{L}\p{M}\p{N}_]+(?:['’-][\p{L}\p{M}\p{N}_]+)*"
  @index ~r/#{@word}|:(?=\s*\\?["“])|,/u

  # The same word grammar on ASCII input avoids Unicode property checks.
  # Keep the opening quote outside the index so it remains a separate token.
  @ascii_index ~r/[A-Za-z0-9_]++(?:['-][A-Za-z0-9_]++)*|:(?=\s*\\?")|,/
  @non_ascii ~r/[\x80-\xff]/

  def windows(text) do
    pattern = if Regex.match?(@non_ascii, text), do: @index, else: @ascii_index
    words = Regex.scan(pattern, text, return: :index) |> List.to_tuple()
    {words, ranges(text, words, tuple_size(words) - 1, [])}
  end

  defp ranges(_, _, -1, windows), do: windows

  defp ranges(text, words, i, windows) do
    [{offset, size}] = elem(words, i)
    word = binary_part(text, offset, size)

    if cue?(word, words, i, text) do
      # Window bounds are indices into the existing scan. A negative
      # start includes any punctuation before the first indexed word.
      first = max(-1, i - @margin)
      last = min(tuple_size(words), i + @margin)

      ranges(text, words, i - 1, merge(windows, first, last))
    else
      ranges(text, words, i - 1, windows)
    end
  end

  defp cue?(<<":", _::binary>>, _, _, _), do: true

  defp cue?(word, words, i, text) when byte_size(word) in 2..@longest_key do
    key = String.downcase(word, :ascii)
    is_map_key(@lexicon, key) and relevant?(key, words, i, text)
  end

  defp cue?(_, _, _, _), do: false

  defp at(words, i, text) when i >= 0 and i < tuple_size(words) do
    [{start, size}] = elem(words, i)
    String.downcase(binary_part(text, start, size), :ascii)
  end

  defp at(_, _, _), do: ""

  # Common words can occur many times in a form. Only open a window
  # when a nearby token can support one of their possible roles.
  defp relevant?("name", words, i, text),
    do:
      at(words, i - 1, text) in ~w(full last first maiden partner's partner’s) or
        at(words, i + 1, text) == "is"

  defp relevant?(key, words, i, text) when key in @modal, do: at(words, i - 1, text) == ","
  defp relevant?(key, words, i, text) when key in @attributes, do: at(words, i + 1, text) == "of"
  defp relevant?("address", words, i, text), do: possessive?(at(words, i - 1, text))

  defp relevant?(source, words, i, text) when source in ~w(by quoting from) do
    String.starts_with?(at(words, i + 1, text), "ex-") or
      Enum.any?(1..6, &possessive?(at(words, i + &1, text)))
  end

  defp relevant?(_, _, _, _), do: true

  defp possessive?(word), do: String.ends_with?(word, ["'s", "’s"])

  defp merge([{start, stop} | rest], first, last) when last >= start, do: [{first, stop} | rest]
  defp merge(windows, first, last), do: [{first, last} | windows]

  def introduction?(left), do: not is_nil(explicit(left) || preceding(left))

  def evidence(left, right, possessive) do
    explicit(left) || preceding(left) || relation(left, right, possessive) ||
      subject(left, right)
  end

  defp explicit(["is", "name", "maiden" | _]), do: {:maiden_name, :personal, 1}

  defp explicit(["is", "name", "full" | rest]), do: owner(rest)
  defp explicit(["is", "name" | rest]), do: owner(rest)
  defp explicit(["name", "partner's" | _]), do: {:partner_name, :personal, 2}

  defp explicit(["?", "name", kind | _]) when kind in ~w(first last maiden),
    do: {:name_question, :personal, 1}

  defp explicit(["me", verb | _]) when verb in ~w(call calls),
    do: {:called_name, :personal, 1}

  defp explicit([delimiter, "name", "full"]) when delimiter in [":", "：", "="],
    do: {:full_name, :personal, 2}

  defp explicit([delimiter, "name", "full", "-"]) when delimiter in [":", "：", "="],
    do: {:full_name, :personal, 2}

  defp explicit(_), do: nil

  defp owner(["my" | _]), do: {:my_name, :personal, 1}
  defp owner(["partner's" | _]), do: {:partner_name, :personal, 2}
  defp owner([who | _]) when who in ~w(his her their), do: {:introduction, :personal, 2}
  defp owner(_), do: nil

  def lowercase_context?(["of", attr | _], _) when attr in ~w(gender surname), do: true
  def lowercase_context?([word | _], _) when word in @verbs, do: true
  def lowercase_context?(_, [%{word: word} | _]) when word == "had" or word in @verbs, do: true
  def lowercase_context?(_, _), do: false

  defp preceding(["to", role | _]) when role in @relations, do: {:assistant_to, :role, 2}
  defp preceding(["with", "up", "follow" | _]), do: {:follow_up_with, :role, 2}
  defp preceding(["starring" | _]), do: {:performer, :role, 1}
  defp preceding(["ex-" <> _, "by" | _]), do: {:attribution, :role, 1}
  defp preceding(["of", attr | _]) when attr in @attributes, do: {:attribute, :role, 1}
  defp preceding([kin | _]) when kin in @kin, do: {:relative, :role, 1}

  defp preceding([prep, verb | _]) when prep in ["at", "to"] and verb in @speech,
    do: {:addressee, :role, 1}

  defp preceding([verb | _]) when verb in @speech, do: {:speaker, :role, 1}
  defp preceding(["to", :person, verb | _]) when verb in @speech, do: {:addressee, :role, 1}
  defp preceding(_), do: nil

  defp relation(_, [kin | _], true) when kin in @kin, do: {:relative, :role, 1}

  defp relation([source | _], _, true) when source in ~w(from by quoting),
    do: {:attribution, :role, 2}

  defp relation([prefix | _], ["address", ":" | _], true)
       when prefix in ~w(here's here there's is was), do: {:address_owner, :role, 1}

  defp relation([verb | _], [who, field | _], _)
       when verb in @verbs and who in @possessive and field in ~w(address number email),
       do: {:contact_recipient, :role, 1}

  defp relation(_, ["fan" | _], _), do: {:performer, :role, 1}

  defp relation(_, [event | _], _) when event in @events,
    do: {:performer, :role, 2}

  @arts ~w(creativity music art works recordings albums songs paintings)
  defp relation([period | context], _, _) when period in @periods do
    if Enum.any?(context, &(&1 in @arts)), do: {:attribution, :role, 1}
  end

  defp relation(_, _, _), do: nil

  defp subject(_, [",", modal, pronoun | _]) when modal in @modal and pronoun in ~w(i you we),
    do: {:direct_address, :role, 1}

  defp subject([], [":", quote | _]) when quote in ["\"", "“"], do: {:dialogue, :role, 1}

  defp subject(left, right) do
    if left == [] or hd(left) in @punctuation or hd(left) in ~w(tell think believe that) do
      predicate(right)
    end
  end

  defp predicate([verb | _]) when verb in @speech, do: {:speaker, :role, 1}

  defp predicate([verb, prep | _]) when verb in @residence and prep in ~w(at on),
    do: {:lives_context, :role, 1}

  defp predicate(["listed" | _]), do: {:listed_subject, :role, 2}

  defp predicate(["spent" | rest]) do
    if Enum.any?(Enum.take(rest, 2), &(&1 in ~w(year years month months summer semester))),
      do: {:duration_subject, :role, 1}
  end

  defp predicate([verb | rest]) when verb in ~w(is was began started will) do
    cond do
      Enum.any?(Enum.take(rest, 2), &(&1 in @activities)) -> {:activity, :role, 1}
      Enum.any?(Enum.take(rest, 2), &(&1 in @traits)) -> {:trait, :role, 1}
      "fan" in Enum.take(rest, 6) -> {:enthusiast, :role, 1}
      true -> nil
    end
  end

  defp predicate(["had", verb | rest]) when verb in @verbs, do: predicate([verb | rest])

  defp predicate([verb, _, who, field | _])
       when verb in @verbs and who in @possessive and field in ~w(address number email),
       do: {:contact_subject, :role, 1}

  defp predicate(_), do: nil
end
