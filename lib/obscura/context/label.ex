defmodule Obscura.Context.Label do
  @moduledoc false

  alias Obscura.Internal.Options

  @enforce_keys [:matchers, :max_gap]
  defstruct @enforce_keys

  @type t :: %__MODULE__{matchers: [{String.t(), Regex.t()}], max_gap: pos_integer()}

  # A label must end at a separator. Never skip another word, field or line.
  @boundary ~S"(?<![\w\p{M}-])"
  @gap ~S"(([ \t]++)(?:[:=#][ \t]*+|is[ \t]++)|[:=#][ \t]*+|[ \t]++)"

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
          [_, gap | whitespace] <- Regex.scan(regex, text, return: :index),
          offsets = offsets(gap, whitespace, policy.max_gap),
          offsets != [],
          reduce: %{} do
        acc ->
          # Aliases like "Employee ID is" and "Employee ID" can share the
          # first offset while only the shorter one allows a retry at IS.
          candidates = Enum.map(offsets, &{&1, label})

          Map.update(acc, hd(offsets), candidates, fn previous ->
            Enum.uniq_by(previous ++ candidates, &elem(&1, 0))
          end)
      end

    positions |> Enum.sort() |> Enum.map(&elem(&1, 1))
  end

  # Prefer the full separator. In "Ticket #123" and "Employee ID IS 483921",
  # the punctuation or verb can instead be the start of the value.
  defp offsets({start, size}, whitespace, limit) do
    sizes =
      case whitespace do
        [{^start, n}] -> [size, n]
        _ -> [size]
      end

    for n <- sizes, n <= limit, do: start + n
  end

  def scan(positions, match_at) do
    try_offset = fn {offset, label} ->
      if match = match_at.(offset), do: {match, label}
    end

    matches =
      for candidates <- positions, result = Enum.find_value(candidates, try_offset), do: result

    # Different label retries can select the same span, even from different
    # full matches. Keep the first occurrence before validation runs.
    Enum.uniq_by(matches, &elem(&1, 0))
  end
end
