defmodule Obscura.Context.Label do
  @moduledoc false

  alias Obscura.Internal.Options

  @enforce_keys [:matchers, :max_gap]
  defstruct @enforce_keys

  @type t :: %__MODULE__{matchers: [{String.t(), Regex.t()}], max_gap: pos_integer()}

  # A label must end at a separator. Never skip another word, field or line.
  @boundary ~S"(?<![\w\p{M}-])"
  @gap ~S"([ \t]*+[:=#][ \t]*+|[ \t]++is[ \t]++|[ \t]++)"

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

  # Index the first byte after each separator once per document. Keep the
  # configured alias for explanations, never a slice of the input.
  def index(nil, _text), do: nil

  def index(%__MODULE__{} = policy, text) do
    for {label, regex} <- policy.matchers,
        [_, {start, size}] <- Regex.scan(regex, text, return: :index),
        size <= policy.max_gap,
        reduce: %{} do
      acc -> Map.put_new(acc, start + size, label)
    end
  end
end
