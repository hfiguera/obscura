defmodule Obscura.Context.Label do
  @moduledoc false

  alias Obscura.Internal.Options

  @enforce_keys [:matchers, :max_gap]
  defstruct @enforce_keys

  @type t :: %__MODULE__{matchers: [{String.t(), Regex.t()}], max_gap: pos_integer()}

  # A label must end at a separator. Never skip another word, field or line.
  @boundary ~S"(?<![\w\p{M}-])"
  @gap ~S"(([ \t]*+[:=#])[ \t]*+|[ \t]++is[ \t]++|[ \t]++)"

  def new!(labels, opts) do
    Options.validate!(opts, [:require_label, :max_gap])
    max_gap = Keyword.get(opts, :max_gap, 16)

    unless Keyword.get(opts, :require_label) == true and is_integer(max_gap) and max_gap > 0 do
      raise ArgumentError, "context_policy requires require_label: true and a positive max_gap"
    end

    if labels == [] or not Enum.all?(labels, &valid_label?/1) do
      raise ArgumentError,
            "expected non-empty, single-line context labels without outer whitespace"
    end

    matchers =
      for label <- Enum.uniq(labels) do
        {label, Regex.compile!(@boundary <> Regex.escape(label) <> @gap, "iu")}
      end

    %__MODULE__{matchers: matchers, max_gap: max_gap}
  end

  defp valid_label?(label) do
    String.valid?(label) and label != "" and String.trim(label) == label and
      not Regex.match?(~r/\R/u, label)
  end

  # Anchor once at definition time. Running against the original document
  # preserves lookbehind, word boundaries and absolute anchors.
  def anchor(pattern) do
    regex = pattern.regex
    %{pattern | regex: Regex.compile!(Regex.source(regex), [:anchored | Regex.opts(regex)])}
  end

  # Keep the first configured alias at each position. Several patterns may
  # reuse these positions, and validators should run in document order.
  def index(nil, _text), do: nil

  def index(%__MODULE__{} = policy, text) do
    positions =
      for {label, regex} <- policy.matchers,
          [_, gap | punctuation] <- Regex.scan(regex, text, return: :index),
          offsets = offsets(gap, punctuation, policy.max_gap),
          offsets != [],
          reduce: %{} do
        acc -> Map.put_new(acc, hd(offsets), {offsets, label})
      end

    positions |> Enum.sort() |> Enum.map(&elem(&1, 1))
  end

  # In "Ticket #123", "#" can be the separator or part of the value.
  # Prefer the complete separator, then try just the preceding whitespace.
  defp offsets({start, size}, punctuation, limit) do
    sizes =
      case punctuation do
        [{_, n}] when n > 1 -> [size, n - 1]
        _ -> [size]
      end

    for n <- sizes, n <= limit, do: start + n
  end

  def scan(regex, text, positions) do
    for {offsets, label} <- positions,
        match = Enum.find_value(offsets, &match_at(regex, text, &1)),
        do: {match, label}
  end

  defp match_at(regex, text, offset) do
    case Regex.run(regex, text, offset: offset, return: :index, capture: :first) do
      [{^offset, size} = match] when size > 0 -> match
      _ -> nil
    end
  end
end
