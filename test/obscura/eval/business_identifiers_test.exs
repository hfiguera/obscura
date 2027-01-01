Code.require_file("../../../eval/business_identifiers/cases.exs", __DIR__)

defmodule Obscura.Eval.BusinessIdentifiersTest do
  use ExUnit.Case, async: true

  alias Obscura.Eval.BusinessIdentifiers

  test "strict labels preserve the annotated entities, byte ranges and surrounding text" do
    opts = BusinessIdentifiers.options(:label)
    samples = BusinessIdentifiers.samples()
    assert Enum.frequencies_by(samples, &length(&1.spans)) == %{0 => 25, 1 => 20, 2 => 5}

    for %{text: text, spans: expected} <- samples do
      assert {:ok, results} = Obscura.analyze(text, opts)
      spans = Enum.map(results, &Map.take(&1, [:entity, :byte_start, :byte_end]))
      assert spans == expected, text
      assert {:ok, result} = Obscura.redact(text, opts)
      assert Enum.map(result.items, & &1.entity) == Enum.map(expected, & &1.entity), text
      assert result.text == replace(text, expected), text
    end
  end

  test "default recognition and the existing nearby-word policy are unchanged" do
    text = "Employee ID: 483921\nOrder: 672184"
    assert {:ok, %{text: ^text}} = Obscura.redact(text)

    assert {:ok, %{text: "Employee ID: [REDACTED]\nOrder: [REDACTED]"}} =
             Obscura.redact(text, BusinessIdentifiers.options(:nearby))
  end

  defp replace(text, spans) do
    Enum.reduce(Enum.reverse(spans), text, fn span, acc ->
      binary_part(acc, 0, span.byte_start) <>
        "[REDACTED]" <>
        binary_part(acc, span.byte_end, byte_size(acc) - span.byte_end)
    end)
  end
end
