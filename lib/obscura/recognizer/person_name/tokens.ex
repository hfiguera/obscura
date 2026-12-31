defmodule Obscura.Recognizer.PersonName.Tokens do
  @moduledoc false

  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Organization
  alias Obscura.Recognizer.PersonName.Context

  # The context index already identifies every word and comma. Only
  # initials and honorifics can extend a word past its indexed end.
  @dotted ~r/\A(?:(?i:#{Obscura.Recognizer.Title.honorific_pattern()})|[\p{Lu}\p{Lt}]\.(?!\p{L}))/u
  @space ~r/\s/u
  @capital ~r/\A[\p{Lu}\p{Lt}][\p{L}\p{M}'’-]+\z/u
  @initial ~r/\A[\p{Lu}\p{Lt}]\.?\z/u
  @particles ~w(al bin da das de del della den der di dos du la le van von)
  @stop ~w(i'm now well so please yes no and or but for with from at in on is was the to as i we my your his her their not who when where while because then he she they it you this that there)
  @labels ~w(email phone mobile fax address password passcode passport pin username ssn dob website credentials)
  @placeholders ~w(unknown anonymous unavailable none null redacted)
  @non_person ~w(support resources account department team)
  @max_parts 6
  @window 512

  def matches(text, words, windows, emails) do
    Enum.flat_map(windows, fn {first, last} ->
      start = if first < 0, do: 0, else: offset(words, first)
      stop = if last == tuple_size(words), do: byte_size(text), else: offset(words, last)
      left = if start == 0, do: [], else: [:boundary]
      tokens = tokenize(text, words, max(first, 0), last, stop, start, [])
      scan(tokens, left, text, emails, [])
    end)
  end

  defp offset(words, index) do
    [{start, _}] = elem(words, index)
    start
  end

  defp tokenize(text, _, last, last, stop, previous, acc) do
    {tokens, _} = gap(text, previous, stop, acc)
    Enum.reverse(tokens)
  end

  defp tokenize(text, words, i, last, stop, previous, acc) do
    [{start, size}] = elem(words, i)
    {acc, previous} = gap(text, previous, start, acc)
    finish = start + size

    finish =
      if finish < stop and :binary.at(text, finish) == ?. and
           dotted?(text, start, finish + 1, stop) do
        finish + 1
      else
        finish
      end

    current = token(text, previous, start, finish - start)
    tokenize(text, words, i + 1, last, stop, finish, [current | acc])
  end

  # A dotted initial only needs one code point of lookahead. Passing the
  # whole remaining window would validate its UTF-8 again for every period.
  defp dotted?(text, start, after_dot, stop) do
    length =
      if after_dot == stop do
        after_dot - start
      else
        {next, _} = String.next_codepoint(binary_part(text, after_dot, stop - after_dot))
        after_dot - start + byte_size(next)
      end

    Regex.match?(@dotted, binary_part(text, start, length))
  end

  defp gap(_, previous, previous, acc), do: {acc, previous}

  defp gap(text, previous, stop, acc) do
    punctuation(binary_part(text, previous, stop - previous), text, previous, previous, acc)
  end

  defp punctuation(<<>>, _, _, previous, acc), do: {acc, previous}

  defp punctuation(<<c, rest::binary>>, text, start, previous, acc)
       when c in [32, 9, 10, 11, 12, 13, ?*, ?\\] do
    punctuation(rest, text, start + 1, previous, acc)
  end

  defp punctuation(<<c::utf8, rest::binary>> = gap, text, start, previous, acc) do
    size = byte_size(gap) - byte_size(rest)

    if c >= 128 and Regex.match?(@space, <<c::utf8>>) do
      punctuation(rest, text, start + size, previous, acc)
    else
      current = token(text, previous, start, size)
      punctuation(rest, text, start + size, start + size, [current | acc])
    end
  end

  defp token(text, previous, start, size) do
    raw = binary_part(text, start, size)
    word = normalize(raw)
    stop = start + size - possessive_size(raw)
    gap = binary_part(text, previous, start - previous)

    %{
      word: word,
      start: start,
      stop: stop,
      kind: classify(raw, word),
      possessive: stop < start + size,
      newline: gap != " " and gap != "" and String.contains?(gap, ["\n", "\r"]),
      formatted: gap != "" and gap != " " and String.contains?(gap, "*")
    }
  end

  defp normalize(raw) do
    word = String.downcase(raw, :ascii)
    if :binary.last(word) in [?s, ?m], do: String.replace(word, "’", "'"), else: word
  end

  defp possessive_size(raw) do
    case :binary.last(raw) do
      ?s -> suffix_size(raw)
      _ -> 0
    end
  end

  defp suffix_size(raw) do
    cond do
      String.ends_with?(raw, "'s") -> 2
      String.ends_with?(raw, "’s") -> 4
      true -> 0
    end
  end

  defp classify(raw, _) when raw in @particles, do: :particle
  defp classify(<<c, _::binary>>, _) when c in ?a..?z, do: :other
  defp classify(<<c, _::binary>>, _) when c < 128 and c not in ?A..?Z, do: :stop
  defp classify(_, word) when word in @stop or word in @labels or word in @placeholders, do: :stop
  defp classify(<<c>>, _) when c in ?A..?Z, do: :initial

  defp classify(raw, _) do
    cond do
      Regex.match?(@capital, raw) -> :name
      Regex.match?(@initial, raw) -> :initial
      true -> :other
    end
  end

  defp scan([], _, _, _, matches), do: Enum.reverse(matches)

  defp scan([first | rest] = tokens, left, text, emails, matches) do
    left = if first.newline and not Context.introduction?(left), do: [], else: left

    case candidate(tokens, left, text, emails) do
      nil ->
        scan(rest, [first.word | Enum.take(left, 4)], text, emails, matches)

      {_, {start, size}} = match ->
        tail = Enum.drop_while(rest, &(&1.start < start + size))
        scan(tail, [:person | Enum.take(left, 4)], text, emails, [match | matches])
    end
  end

  defp candidate([%{kind: kind} = first | _] = tokens, left, text, emails)
       when kind in [:name, :initial] do
    {parts, right} = read(tokens, [], first.start, text, emails)
    resolve(parts, left, right)
  end

  # Some contact forms and personal attributes are entirely lower case.
  # Only consider a single word when both its shape and context agree.
  defp candidate([%{kind: :other} = word | rest], left, _, _) do
    if (word.possessive or Context.lowercase_context?(left, rest)) and word.word not in @stop and
         Regex.match?(~r/\A\p{Ll}[\p{L}'’-]+\z/u, word.word) do
      case resolve([word], left, rest) do
        {tag, _} = match
        when tag in [:address_owner, :attribute, :contact_subject, :contact_recipient] ->
          match

        _ ->
          nil
      end
    end
  end

  defp candidate(_, _, _, _), do: nil

  defp read([token | rest] = tokens, parts, start, text, emails)
       when token.kind in [:name, :initial, :particle] and length(parts) < @max_parts and
              token.stop - start <= @window do
    cond do
      boundary?(token, rest, parts, text, emails) -> {parts, tokens}
      token.possessive -> {[token | parts], rest}
      true -> read(rest, [token | parts], start, text, emails)
    end
  end

  defp read(tokens, parts, _, _, _), do: {parts, tokens}

  defp boundary?(token, rest, parts, text, emails) do
    Map.has_key?(emails, token.start) or label?(token, rest, parts, text) or
      not connected?(text, parts, token, rest)
  end

  defp label?(token, rest, parts, text) do
    if Enum.any?(Enum.take(rest, 3), &(&1.word in [":", "：", "="])) do
      Fields.person_label?(text, token.start, complete?(parts))
    else
      false
    end
  end

  defp connected?(_, [], _, _), do: true

  defp connected?(text, [last | _] = parts, token, rest) do
    case binary_part(text, last.stop, token.start - last.stop) do
      " " ->
        true

      "" ->
        false

      gap ->
        Regex.match?(~r/\A(?:\h+|\h*\R\h*)\z/u, gap) and
          (not complete?(parts) or not token.newline or continuation?(text, rest))
    end
  end

  defp complete?([%{kind: :name}, _ | _]), do: true
  defp complete?(_), do: false

  defp continuation?(text, [%{kind: kind, newline: false} = next | _])
       when kind in [:name, :initial], do: Fields.person_label?(text, next.start, true)

  defp continuation?(_, _), do: true

  defp resolve([], _, _), do: nil

  defp resolve([last | parts], left, right) when last.kind in [:initial, :particle],
    do: resolve(parts, left, [last | right])

  defp resolve([last | _] = parts, left, right) do
    first = List.last(parts)
    count = Enum.count(parts, &(&1.kind != :particle))
    following = right |> Enum.take(7) |> Enum.map(& &1.word)

    with {tag, strength, minimum} <- Context.evidence(left, following, last.possessive),
         true <- count >= minimum,
         false <- last.word in @non_person,
         true <- valid_context?(tag, count, right),
         true <- allowed?(last, strength, count) do
      {tag, {first.start, last.stop - first.start}}
    else
      _ -> nil
    end
  end

  # Exclude formatted headings from dialogue and field labels from answers.
  defp valid_context?(:dialogue, 1, [colon, quote | _]),
    do: not quote.formatted and not colon.formatted

  defp valid_context?(:dialogue, _, _), do: false
  defp valid_context?(:name_question, _, [%{word: ":"} | _]), do: false
  defp valid_context?(_, _, _), do: true

  # An ambiguous sector word can be a surname in an explicit two-part
  # introduction. Legal endings remain strong organization evidence.
  defp allowed?(last, strength, count) do
    case Organization.suffix_role(last.word) do
      :ambiguous -> strength == :personal and count == 2
      :organization -> false
      :none -> true
    end
  end
end
