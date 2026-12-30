# Classify annotations independently of the recognizer. Keep only categories.
alias Obscura.Eval.Operational.Dataset

defmodule CardLabels do
  @moduledoc false
  def category(_text, %{source_entity: "cvv"}), do: :cvv

  def category(text, span) do
    value = binary_part(text, span.byte_start, span.byte_end - span.byte_start)
    digits = String.replace(value, [" ", "-"], "")
    true = Regex.match?(~r/\A[0-9]{12,19}\z/, digits)

    # Walk left to right, doubling positions with the same parity as the length.
    sum =
      digits
      |> String.to_charlist()
      |> Enum.with_index()
      |> Enum.map(fn {ch, index} ->
        digit = ch - ?0

        if rem(byte_size(digits) - index, 2) == 0,
          do: div(2 * digit, 10) + rem(2 * digit, 10),
          else: digit
      end)
      |> Enum.sum()

    cond do
      rem(sum, 10) != 0 -> :invalid
      byte_size(digits) == 12 -> :short
      true -> :long
    end
  end
end

labels =
  for name <- Dataset.names(), into: %{} do
    {:ok, data} = Dataset.load(name)

    rows =
      for sample <- data.samples do
        for span <- sample.spans,
            span.entity == :credit_card,
            do: CardLabels.category(sample.text, span)
      end

    digest =
      :crypto.hash(:sha256, Jason.encode!(Enum.map(data.samples, & &1.text))) |> Base.encode16()

    {name, [digest, rows]}
  end

[output] = System.argv()
File.write!(output, Jason.encode!(labels))
