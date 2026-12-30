defmodule Obscura.Recognizer.PersonName.Tokens do
  @moduledoc false

  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Organization

  # Match only the cue. The same parser owns the name after every cue.
  # Each entry fixes the metadata tag and minimum number of name parts.
  @cues [
    {:my_name, ~S"my\h+(?:full\h+)?name\h+is", 1},
    {:introduction, ~S"(?:his|her|their)\h+(?:full\h+)?name\h+is", 2},
    {:partner_name, ~S"partner['’]s\h+name(?:\h+is)?", 2},
    {:called_name, ~S"calls\h+me", 1},
    {:people_call_me, ~S"people\h+call\h+me", 1},
    {:last_name_question, ~S"last\h+name\?", 1},
    {:maiden_name, ~S"maiden\h+name\h+is", 1},
    {:follow_up_with, ~S"follow\h+up\h+with", 2},
    {:assistant_to, ~S"assistant\h+to", 2},
    {:starring, ~S"starring", 1},
    {:says_person, ~S"says", 1}
  ]

  @alternatives Enum.map_join(@cues, "|", fn {_, cue, _} -> "(#{cue})" end)
  @cue Regex.compile!("\\b(?:#{@alternatives})\\s+", "iu")
  # A bare "Name" can just as easily label a product or an organization.
  @full_name ~r/^\h*(?:[-*]\h+)?(?:\*\*)?full\h+name(?:\*\*)?\h*[:=：](?:\*\*)?\h*/imu
  @word ~r/\G(?:[\p{Lu}\p{Lt}]\.(?!\p{L})|[\p{L}\p{M}]+(?:['’-][\p{L}\p{M}]+)*)(?![\p{L}\p{N}\p{M}_])/u
  @honorific ~r/\G#{Obscura.Recognizer.Title.honorific_pattern()}(?=\s)/iu
  @field ~r/\G(?:(?:first|last|full)\h+name|account\h+(?:id|number)|(?:api|secret)\h+key|date\h+of\h+birth|user\h+id)\h*[:=：]/iu
  @gap ~r/\G(?:\h*\R\h*|\h+)/u
  @initial ~r/\A[\p{Lu}\p{Lt}]\.?\z/u
  @capital ~r/\A[\p{Lu}\p{Lt}]/u
  @particles ~w(al bin da das de del della den der di dos du la le van von)
  @stop ~w(and or but for with from at in on is was the to as i we my your his her their not who when where while because then)
  @labels ~w(email phone mobile fax address password passcode passport pin username ssn dob website credentials)
  @placeholders ~w(unknown anonymous unavailable none null redacted)
  @non_person ~w(support resources account department team)
  @max_parts 6
  @window 512

  @spec cues(String.t()) :: [{non_neg_integer(), atom(), pos_integer()}]
  def cues(text) do
    fields =
      for [{start, length}] <- Regex.scan(@full_name, text, return: :index),
          do: {start + length, :full_name, 2}

    fields ++
      for [{start, length} | groups] <- Regex.scan(@cue, text, return: :index) do
        index = Enum.find_index(groups, fn {i, _} -> i >= 0 end)
        {pattern, _, minimum} = Enum.at(@cues, index)
        {start + length, pattern, minimum}
      end
  end

  @spec matches(String.t(), list(), map()) :: [{atom(), {non_neg_integer(), pos_integer()}}]
  def matches(text, cues, emails) do
    for {start, pattern, minimum} <- cues,
        tokens = read(window(text, start), 0, start, emails, []),
        stop = finish(tokens, minimum),
        stop != nil do
      {pattern, {start, stop}}
    end
  end

  # Offsets always refer to the original UTF-8 binary. Keep only a bounded
  # sequence of tokens, even if the entire document is capitalized.
  defp window(text, start) do
    size = min(@window, byte_size(text) - start)
    prefix = binary_part(text, start, size)
    if size == @window, do: valid_prefix(prefix), else: prefix
  end

  defp valid_prefix(prefix) do
    if String.valid?(prefix),
      do: prefix,
      else: valid_prefix(binary_part(prefix, 0, byte_size(prefix) - 1))
  end

  defp read(_, _, _, _, tokens) when length(tokens) == @max_parts, do: tokens

  defp read(text, pos, base, emails, tokens) do
    with [{^pos, size}] <- Regex.run(@word, text, offset: pos, return: :index),
         false <- Map.has_key?(emails, base + pos),
         false <- Fields.person_label?(text, pos),
         nil <- Regex.run(@honorific, text, offset: pos),
         nil <- Regex.run(@field, text, offset: pos),
         word = binary_part(text, pos, size),
         kind when kind != :stop <- classify(word, tokens) do
      stop = pos + size
      more(text, stop, base, emails, [{kind, word, stop} | tokens])
    else
      _ -> tokens
    end
  end

  defp more(text, stop, base, emails, tokens) do
    case Regex.run(@gap, text, offset: stop, return: :index) do
      [{_, size}] ->
        gap = binary_part(text, stop, size)

        if complete?(tokens) and String.contains?(gap, ["\n", "\r"]) do
          tokens
        else
          read(text, stop + size, base, emails, tokens)
        end

      nil ->
        tokens
    end
  end

  defp complete?([{:name, _, _}, _ | _]), do: true
  defp complete?(_), do: false

  defp classify(word, tokens) do
    lower = String.downcase(word)

    cond do
      lower in @stop or lower in @labels or lower in @placeholders -> :stop
      word in @particles and tokens != [] -> :particle
      Regex.match?(@initial, word) -> :initial
      Regex.match?(@capital, word) -> :name
      true -> :stop
    end
  end

  # Particles and initials need a following surname. Do not allow a suffix
  # such as "Bank" to veto a middle name in "Alex Bank Smith".
  defp finish([{:name, last, stop} | _] = tokens, minimum) do
    parts = Enum.count(tokens, fn {kind, _, _} -> kind != :particle end)

    if parts >= minimum and String.downcase(last) not in @non_person and
         not Organization.suffix?(last),
       do: stop
  end

  defp finish([_ | rest], minimum), do: finish(rest, minimum)
  defp finish([], _), do: nil
end
