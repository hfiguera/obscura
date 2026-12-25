defmodule Obscura.Eval.RedactionCoverageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Eval.RedactionCoverage
  alias Obscura.Recognizer.PatternDefinition

  test "scores only replacements that survive anonymizer conflict resolution" do
    # The longer candidate wins. The shorter candidate would have hidden the last two bytes.
    text = "abcdefghi"
    runtime = pattern_runtime([{:person, ~r/abcdef/}, {:location, ~r/efgh/}])
    assert {:ok, [_, _]} = Obscura.analyze(text, profile: runtime)
    assert {:ok, %{text: "[REDACTED]ghi"}} = Obscura.redact(text, profile: runtime)

    sample = %{text: text, spans: [span(:location, 4, 8), span(:person, 6, 8)]}
    assert {:ok, result} = RedactionCoverage.run([sample], runtime)
    assert result.total == %{total: 2, fully_covered: 0, partially_covered: 1, exposed: 1}
    assert result.per_entity.location.partially_covered == 1
    assert result.per_entity.person.exposed == 1
    assert result.documents_with_uncovered_pii == 1
    assert result.replaced_bytes == 6
    assert result.replaced_bytes_outside_annotations == 4
  end

  test "uses source bytes after a length-changing replacement and ignores predicted type" do
    text = "é X1 東京"
    runtime = pattern_runtime([{:person, ~r/X1|東京/u}])
    assert {:ok, %{text: "é [REDACTED] [REDACTED]"}} = Obscura.redact(text, profile: runtime)
    sample = %{text: text, spans: [span(:location, 6, 12), span(:id, 3, 5)]}
    assert {:ok, result} = RedactionCoverage.run([sample], runtime)
    assert result.total.fully_covered == 2
    assert result.documents_with_uncovered_pii == 0
    assert result.replaced_bytes == 8
    assert result.replaced_bytes_outside_annotations == 0
    assert RedactionCoverage.subset(result, [:location, :email]) == result.per_entity.location
  end

  test "adjacent replacements cover a span, but a gap counts as partial coverage" do
    gold = [span(:street_address, 2, 10)]
    full = RedactionCoverage.score(gold, [item(6, 12), item(0, 6)])
    partial = RedactionCoverage.score(gold, [item(0, 6), item(7, 12)])
    assert full.total.fully_covered == 1
    assert full.replaced_bytes_outside_annotations == 4
    assert partial.total.partially_covered == 1
    assert partial.documents_with_uncovered_pii == 1
  end

  test "overlapping annotations count independently without double counting bytes" do
    gold = [span(:person, 1, 5), span(:location, 2, 7), span(:id, 8, 10)]
    report = RedactionCoverage.score(gold, [item(0, 8)])
    assert report.total == %{total: 3, fully_covered: 2, partially_covered: 0, exposed: 1}
    assert report.replaced_bytes_outside_annotations == 2
  end

  test "keeps unsupported gold, empty documents and unannotated replacements in the denominator" do
    assert {:ok, runtime} = Obscura.Profile.prepare(:fast)
    email = "coverage-canary@example.com"

    samples = [
      %{text: email, spans: []},
      %{text: "", spans: []},
      %{text: "QZ", spans: [span(:unknown, 0, 2)]}
    ]

    assert {:ok, report} = RedactionCoverage.run(samples, runtime)
    assert report.documents == 3
    assert report.documents_with_uncovered_pii == 1
    assert report.per_entity.unknown.exposed == 1
    assert report.replaced_bytes_outside_annotations == byte_size(email)
    refute Jason.encode!(report) =~ "canary"
    refute Jason.encode!(report) =~ "[EMAIL]"
  end

  test "fails the run on redaction errors and rejects operators that may retain source bytes" do
    assert {:ok, runtime} = Obscura.Profile.prepare(:fast)
    samples = [%{text: "ok", spans: []}, %{text: <<255>>, spans: []}]
    assert {:error, :redaction_failed} = RedactionCoverage.run(samples, runtime)

    assert_raise ArgumentError, fn ->
      RedactionCoverage.score([span(:phone, 0, 4)], [%{item(0, 4) | operator: :mask}])
    end
  end

  property "interval coverage agrees with the set of replaced bytes, including duplicates" do
    check all(ranges <- list_of(tuple({integer(0..24), integer(1..8)}), max_length: 20)) do
      items = Enum.map(ranges, fn {start, length} -> item(start, start + length) end)
      report = RedactionCoverage.score([span(:person, 8, 16)], items)
      covered = MapSet.new(for {start, length} <- ranges, i <- start..(start + length - 1), do: i)
      outside = MapSet.difference(covered, MapSet.new(8..15))

      bucket =
        case MapSet.size(covered) - MapSet.size(outside) do
          0 -> :exposed
          8 -> :fully_covered
          _ -> :partially_covered
        end

      assert report.total[bucket] == 1
      assert report.replaced_bytes == MapSet.size(covered)
      assert report.replaced_bytes_outside_annotations == MapSet.size(outside)
    end
  end

  defp span(entity, first, last), do: %{entity: entity, byte_start: first, byte_end: last}

  defp item(first, last),
    do: %{operator: :replace, source_byte_start: first, source_byte_end: last}

  defp pattern_runtime(patterns) do
    {:ok, runtime} = Obscura.Profile.prepare(:fast)

    recognizers =
      Enum.map(patterns, fn {entity, regex} ->
        PatternDefinition.new!(
          name: entity,
          entity: entity,
          patterns: [%{name: entity, regex: regex, score: 0.9}]
        )
      end)

    %{
      runtime
      | analyzer_options: [
          entities: Keyword.keys(patterns),
          built_ins: false,
          recognizers: recognizers
        ]
    }
  end
end
