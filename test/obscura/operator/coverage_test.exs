defmodule Obscura.Anonymizer.CoverageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  defp span(entity, first, last), do: %{entity: entity, byte_start: first, byte_end: last}

  test "crossing chains merge transitively without absorbing adjacent spans or gaps" do
    text = "éAbc東京Z!"

    spans = [
      span(:person, 4, 8),
      span(:person, 0, 3),
      span(:phone, 11, 12),
      span(:location, 2, 5),
      span(:location, 5, 11)
    ]

    assert {:ok, %{text: "[REDACTED][PHONE]!", items: [first, second]} = result} =
             Obscura.anonymize(text, spans)

    assert {first.source_byte_start, first.source_byte_end} == {0, 11}
    assert {second.replacement_byte_start, second.replacement_byte_end} == {10, 17}
    assert {:ok, ^result} = Obscura.anonymize(text, Enum.reverse(spans))
  end

  test "a containing placeholder wins over nested spans and duplicate ranges" do
    outer = span(:email, 0, 9)
    inner = span(:domain, 2, 9)

    assert {:ok, %{text: "[EMAIL]", items: [%{entity: :email}]}} =
             Obscura.anonymize("a@foo.com", [inner, outer, outer])
  end

  test "placeholder collections merge unless an explicit conflict policy takes precedence" do
    spans = [span(:email, 0, 5), span(:phone, 3, 6)]
    assert {:ok, %{text: "[REDACTED]!"}} = Obscura.anonymize("abcdef!", spans)

    assert {:ok, %{text: "[EMAIL]f!"}} =
             Obscura.anonymize("abcdef!", spans, conflict_strategy: :prefer_longer)

    operators = %{
      default: %{type: :replace, value: "private"},
      email: %{type: :replace, value: "email"}
    }

    assert {:ok, %{text: "private!"}} = Obscura.anonymize("abcdef!", spans, operators: operators)

    assert {:ok, %{text: "mixed!"}} =
             Obscura.anonymize("abcdef!", spans,
               operators: Map.put(operators, :redacted, %{type: :replace, value: "mixed"})
             )

    assert {:ok, %{text: "emailf!"}} =
             Obscura.anonymize("abcdef!", spans,
               operators: Map.put(operators, :conflict_policy, :prefer_longer)
             )
  end

  test "a separate mask does not disable full replacement of crossing spans" do
    spans = [span(:person, 0, 5), span(:email, 3, 6), span(:phone, 7, 10)]
    operators = %{phone: %{type: :mask, keep_last: 1}}

    assert {:ok, %{text: "[REDACTED] **3"}} =
             Obscura.anonymize("abcdef 123", spans, operators: operators)
  end

  test "crossing replacements and deletions never fall back to a partial default mask" do
    spans = [span(:person, 0, 5), span(:email, 3, 6)]

    operators = %{
      default: %{type: :mask, keep_last: 1},
      person: %{type: :replace, value: "person"},
      email: %{type: :replace, value: "email"}
    }

    assert {:ok, %{text: "[REDACTED]!"}} =
             Obscura.anonymize("abcdef!", spans, operators: operators)

    assert {:ok, %{text: "!", items: [%{operator: :redact}]}} =
             Obscura.anonymize("abcdef!", spans,
               operators: %{operators | email: %{type: :redact}}
             )
  end

  test "policies that retain overlaps merge full replacements and reject ambiguous masks" do
    spans = [span(:email, 0, 5), span(:phone, 3, 6)]

    for strategy <- [false, :none, :presidio_like] do
      operators = %{conflict_policy: strategy}

      assert {:ok, %{text: "[REDACTED]!"}} =
               Obscura.anonymize("abcdef!", spans, operators: operators)

      assert {:error,
              %Obscura.Anonymizer.Error{field: :conflict_strategy, reason: :overlapping_spans}} =
               Obscura.anonymize("abcdef!", spans,
                 operators: Map.put(operators, :email, %{type: :mask})
               )
    end
  end

  test "partial masks keep their original boundaries" do
    spans = [span(:email, 0, 5), span(:phone, 3, 6)]

    assert {:ok, %{text: "****ef!"}} =
             Obscura.anonymize("abcdef!", spans,
               operators: %{email: %{type: :mask, keep_last: 1}}
             )
  end

  property "full replacements preserve exactly the union of requested bytes" do
    check all(ranges <- list_of(tuple({integer(0..24), integer(1..8)}), max_length: 20)) do
      spans = for {a, n} <- ranges, do: span(:person, a, a + n)
      expected = for {a, n} <- ranges, i <- a..(a + n - 1), into: MapSet.new(), do: i

      for opts <- [
            [],
            [operators: %{default: %{type: :redact}}],
            [operators: %{phone: %{type: :mask}}],
            [conflict_strategy: :none],
            [conflict_strategy: :presidio_like]
          ] do
        assert {:ok, %{items: items}} = Obscura.anonymize(String.duplicate("x", 32), spans, opts)
        actual = for item <- items, i <- item.source_byte_start..(item.source_byte_end - 1), do: i
        assert actual == Enum.sort(expected)
      end
    end
  end
end
