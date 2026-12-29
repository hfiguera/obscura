defmodule Obscura.Recognizer.DateTime do
  @moduledoc """
  Conservative deterministic date/time recognizer.

  The pattern set follows Presidio's generic date recognizer shape while keeping
  ambiguous short forms out of the default deterministic-plus profile.
  """

  @behaviour Obscura.Recognizer

  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Pattern
  alias Obscura.Recognizer.SpanHelpers

  @months ~w(january february march april may june july august september october november december)
  @month_numbers for {name, number} <- Enum.with_index(@months, 1),
                     key <- [name, binary_part(name, 0, 3)],
                     into: %{},
                     do: {key, number}
  @month_names @month_numbers |> Map.keys() |> Enum.sort() |> Enum.join("|")
  @weekday ~S"(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)"
  @clock ~S"(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d+)?)?"
  @clock_12 ~S"(?:0?[1-9]|1[0-2]):[0-5]\d(?::[0-5]\d)?[ \t]*(?:[ap]m\b|[ap]\.m\b\.?)(?:[ \t]+(?:[ECMP][DS]T|UTC|GMT)\b)?"
  @zone ~S"(?:Z|[+-](?:(?:0\d|1[0-3]):[0-5]\d|14:00))"

  # A single space joins a date to an explicit AM/PM clock or a local
  # clock with seconds. Don't take the first half of a range or zoned time.
  @local_seconds ~S"(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d\b"
  @local_end ~S"(?![:.]\w|[ \t]*(?:(?:[-+]|–)[ \t]*\d|[ap]\.?m\b|UTC\b|GMT\b))"
  @timestamp_tail "(?:[ ](?:#{@clock_12}(?!:\\w)|#{@local_seconds}#{@local_end}))?"

  # \K excludes the cue and its punctuation from the match, including
  # when :include_text is false. Never look across a record boundary.
  @field ~S"['\x22]?(?:[ \t]*[:=][ \t]*['\x22]?|[ \t]+(?:is[ \t]+)?)"

  # A cookie's Expires attribute is protocol metadata. Do not send
  # fragments of it to date operators, even when the cookie is logged.
  @cookie_expiry ~S";[ \t]*expires=[ \t]*[a-z]{3},[ \t]+\d{2}[ \t]+[a-z]{3}[ \t]+\d{4}[ \t]+\d{2}:\d{2}:\d{2}[ \t]+GMT\b(*SKIP)(*F)"

  # Require a possible separator after a digit or an eight-digit date.
  # Then scan only the groups with a matching date or clock structure.
  @candidate ~r/\d(?:[-.\/:hH]\d|-[A-Za-z]{3}-|\d{7}|,?[ \t])/
  @patterns [
    {~r/\d(?:-\d{1,2}-|\/\d{1,2}\/|\.\d{1,2}\.|-[A-Za-z]{3}-)\d/,
     [
       {:iso_timestamp,
        ~r/\b\d{4}-\d{2}-\d{2}(?:T|[ \t]+)#{@clock}\b(?![:.+-]\d|[ \t]*[ap]\.?m\b)/i},
       {:iso_8601_tz, ~r/\b\d{4}-\d{2}-\d{2}(?:T|[ \t]+)#{@clock}#{@zone}\b(?!:\d)/i},
       {:yyyy_mm_dd, ~r/\b\d{4}-\d{1,2}-\d{1,2}\b/},
       {:yyyy_slash_mm_dd, ~r/\b\d{4}\/\d{1,2}\/\d{1,2}\b/},
       {:slash_date, ~r/\b\d{1,2}\/\d{1,2}\/(?:\d{4}\b#{@timestamp_tail}|\d{2}\b)/ix},
       {:dash_date, ~r/\b\d{1,2}-\d{1,2}-\d{4}\b/},
       {:dot_date,
        ~r"""
        \b(?:version|release|build)[ \t]*+(?:[:=][ \t]*)?\d+(?:\.\d+)+(*SKIP)(*F)|
        (?<!\d\.)\b\d{1,2}\.\d{1,2}\.(?:\d{4}|\d{2})\b(?!\.\d)
        """ix},
       {:month_abbrev, ~r/\b\d{1,2}-[a-z]{3}-(?:\d{4}|\d{2})\b/i}
     ]},
    {~r/(?:\d[ \t]+[a-zA-Z]{3,9}\.?|\b\d{1,2},?)[ \t]+\d{4}\b/,
     [
       {:named_date,
        ~r"""
        #{@cookie_expiry}|
        \b(?:
          (?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),[ \t]+
          | #{@weekday},[ \t]+(?=[a-z])
        )?
        (?:\d{1,2}[ \t]+(?:#{@month_names})\.?|(?:#{@month_names})\.?[ \t]+\d{1,2},?)
        [ \t]+\d{4}\b#{@timestamp_tail}
        """ix}
     ]},
    {~r/\d{8}/,
     [
       {:compact_date,
        ~r/\b(?:dob|date(?:[ \t]+of[ \t]+birth)?|born[ \t]+on)\b#{@field}\K\d{8}\b/i}
     ]},

    # A clock needs an explicit marker, a range, or nearby time context.
    # Avoid matching parts of MAC addresses and longer, malformed times.
    {~r/\d[:hH][0-5]\d/,
     [
       {:clock,
        ~r"""
        #{@cookie_expiry}|
        (?<!\w)(?<![0-9a-f]{2}:)
        (?:
          #{@clock_12}
          |
          #{@clock}(?:#{@zone}|[ \t]+(?:UTC|GMT)|[ \t]*[-–][ \t]*#{@clock})\b
        )
        (?!:\w)
        """ixu},
       {:contextual_clock,
        ~r"""
        \b(?:time|at|until)\b#{@field}\K
        (?:#{@clock}|(?:[01]\d|2[0-3])h[0-5]\d)\b
        (?![:.]\w|[+-]\d|[ \t]*[ap]\.?m\b)
        """ixu}
     ]}
  ]

  @impl true
  def name, do: :date_time

  @impl true
  def supported_entities, do: [:date_time]

  @impl true
  def entity, do: :date_time

  @impl true
  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    if Deterministic.enabled?(opts, :date_time) and
         Regex.match?(@candidate, text) do
      text
      |> candidate_patterns()
      |> Enum.flat_map(fn {pattern, regex} ->
        Pattern.scan(text, regex,
          entity: :date_time,
          source_entity: "DATE_TIME",
          recognizer: :date_time,
          pattern: pattern,
          score: score(pattern),
          validate: &validate(&1, pattern),
          explain: Keyword.get(opts, :explain, false),
          include_text: Keyword.get(opts, :include_text, true),
          allow_list: Keyword.get(opts, :allow_list)
        )
      end)
      |> SpanHelpers.prefer_longest()
    else
      []
    end
  end

  defp candidate_patterns(text) do
    for {cue, patterns} <- @patterns, Regex.match?(cue, text), pattern <- patterns, do: pattern
  end

  defp validate(_, pattern) when pattern in [:clock, :contextual_clock], do: :ok

  defp validate(<<date::binary-size(10), _::binary>>, pattern)
       when pattern in [:iso_timestamp, :iso_8601_tz] do
    validate(date, :yyyy_mm_dd)
  end

  defp validate(
         <<year::binary-size(4), month::binary-size(2), day::binary-size(2)>>,
         :compact_date
       ),
       do: calendar_date(year, month, day)

  defp validate(value, pattern) when pattern in [:month_abbrev, :named_date] do
    parts =
      value
      |> date_part()
      |> String.downcase()
      |> String.split(["-", " ", "\t", ",", "."], trim: true)

    [first, second, year] =
      case parts do
        [_weekday, _, _, _] -> tl(parts)
        _ -> parts
      end

    case Map.fetch(@month_numbers, first) do
      {:ok, month} -> calendar_date(year, month, second)
      :error -> calendar_date(year, Map.get(@month_numbers, second, 0), first)
    end
  end

  defp validate(value, pattern) do
    [first, middle, last] = String.split(date_part(value), ["-", "/", "."])

    cond do
      pattern in [:yyyy_mm_dd, :yyyy_slash_mm_dd] -> calendar_date(first, middle, last)
      pattern == :dot_date -> calendar_date(last, middle, first)
      byte_size(last) == 4 and String.to_integer(first) > 12 -> calendar_date(last, middle, first)
      true -> calendar_date(last, first, middle)
    end
  end

  defp date_part(value) do
    if String.contains?(value, ":") do
      hd(String.split(value, ~r/ \d{1,2}:/, parts: 2))
    else
      value
    end
  end

  defp calendar_date("0000", _, _), do: {:error, :invalid_date}

  defp calendar_date(year, month, day) do
    month = if is_integer(month), do: month, else: String.to_integer(month)

    case Date.new(String.to_integer(year), month, String.to_integer(day)) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, :invalid_date}
    end
  end

  defp score(:iso_timestamp), do: 0.76
  defp score(:iso_8601_tz), do: 0.8
  defp score(_pattern), do: 0.6
end
