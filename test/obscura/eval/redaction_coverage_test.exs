defmodule Obscura.Eval.RedactionCoverageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Eval.Metrics
  alias Obscura.Eval.RedactionCoverage
  alias Obscura.Eval.Report
  alias Obscura.Fixtures.ObscuraAnalyzerAdapter
  alias Obscura.Recognizer.PatternDefinition

  test "benchmark replacement retains coverage ranges lost when converting predictions" do
    runtime = pattern_runtime([{:person, ~r/abcdef/}, {:location, ~r/efgh/}])
    sample = %{text: "abcdefghi", spans: [span(:location, 6, 8)]}

    assert {:ok, [row]} =
             RedactionCoverage.run_samples([sample], :fast, fn sample ->
               {:ok, [prediction], results} =
                 ObscuraAnalyzerAdapter.analyze_with_results(sample.text,
                   profile: runtime,
                   conflict_strategy: :prefer_longer
                 )

               assert prediction.byte_end == 6

               {:ok, %{expected: sample.spans, predicted: [prediction], latency_ms: 1.25},
                results}
             end)

    metrics = Metrics.score_results([row], :fast)
    assert metrics.latency.mean_ms == 1.25
    assert metrics.strict.true_positives == 0
    assert metrics.redaction_coverage.total.fully_covered == 1
    assert metrics.redaction_coverage.replaced_bytes == 8
    assert metrics.redaction_coverage.over_redaction_rate == 6 / 8
    refute Jason.encode!(metrics.redaction_coverage) =~ "abcdef"
  end

  test "reports pool bytes across documents and templates, including unsupported spans" do
    rows = [
      measured_row(:a, [span(:email, 0, 6), span(:unknown, 4, 8)], [item(0, 7)]),
      measured_row(:a, [span(:email, 0, 2)], []),
      measured_row(:b, [], [item(0, 3)])
    ]

    metrics = Metrics.score_results(rows, :fast)
    summary = metrics.redaction_coverage
    assert summary.documents == 3
    assert summary.documents_with_uncovered_pii == 2
    assert summary.document_gap_rate == 2 / 3
    assert summary.total == %{total: 3, fully_covered: 1, partially_covered: 1, exposed: 1}
    assert summary.fully_covered_rate == 1 / 3
    assert summary.per_entity.email.exposed == 1
    assert summary.per_entity.unknown.partially_covered == 1
    assert summary.annotated_bytes == 10
    assert summary.covered_bytes == 7
    assert summary.uncovered_bytes == 3
    assert summary.annotated_byte_coverage == 7 / 10
    assert summary.replaced_bytes_outside_annotations == 3
    assert summary.replaced_bytes == 10
    assert summary.over_redaction_rate == 3 / 10
    assert metrics.per_template.a.redaction_coverage.over_redaction_rate == 0.0
    assert metrics.per_template.b.redaction_coverage.over_redaction_rate == 1.0
    assert is_nil(metrics.per_template.b.redaction_coverage.annotated_byte_coverage)
  end

  test "distinguishes zero denominators from unavailable coverage" do
    row = measured_row(:a, [], [])
    metrics = Metrics.score_results([row], :fast)
    assert is_nil(metrics.redaction_coverage.fully_covered_rate)
    assert is_nil(metrics.redaction_coverage.annotated_byte_coverage)
    assert is_nil(metrics.redaction_coverage.over_redaction_rate)
    assert metrics.redaction_coverage.document_gap_rate == 0.0

    report = Report.build(metrics: metrics, dataset: %{name: "empty", sample_count: 1})
    assert Report.markdown(report) =~ "| Over-redaction rate | n/a |"
    detection_only = Map.delete(row, :redaction_coverage)

    for rows <- [[], [detection_only], [row, detection_only]] do
      refute Map.has_key?(Metrics.score_results(rows, :fast), :redaction_coverage)
    end
  end

  test "a replacement error discards partial results without returning source text" do
    assert {:error, :redaction_failed} =
             RedactionCoverage.run_samples([%{text: "ok"}, %{text: "secret"}], :fast, fn sample ->
               matches = if sample.text == "ok", do: [], else: [span(:email, 0, 99)]
               {:ok, %{expected: []}, matches}
             end)
  end

  test "default redaction covers both tails of crossing detections" do
    text = "abcdefghi"
    runtime = pattern_runtime([{:person, ~r/abcdef/}, {:location, ~r/efgh/}])
    assert {:ok, [_, _]} = Obscura.analyze(text, profile: runtime)
    assert {:ok, %{text: "[REDACTED]i"}} = Obscura.redact(text, profile: runtime)

    assert {:ok, %{text: "[REDACTED][REDACTED]i"}} =
             Obscura.redact(text, profile: runtime, conflict_strategy: :prefer_longer)

    sample = %{text: text, spans: [span(:location, 4, 8), span(:person, 6, 8)]}
    assert {:ok, result} = RedactionCoverage.run([sample], runtime)
    assert result.total == %{total: 2, fully_covered: 2, partially_covered: 0, exposed: 0}
    assert result.per_entity.location.fully_covered == 1
    assert result.per_entity.person.fully_covered == 1
    assert result.documents_with_uncovered_pii == 0
    assert result.replaced_bytes == 8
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

  test "strict precision counts offset and label errors even when the bytes are covered" do
    runtime = pattern_runtime([{:person, ~r/Anna|Jo|Lee/}, {:location, ~r/Tokyo/}])

    sample = %{
      text: "Anna Jo Lee",
      spans: [span(:person, 0, 4), span(:person, 5, 6), span(:location, 8, 11)]
    }

    assert {:ok, metrics} = RedactionCoverage.precision([sample], runtime, [:person, :location])
    assert metrics.true_positives == 1
    assert metrics.offset_mismatches == 1
    assert metrics.wrong_entity_type == 1
    assert metrics.total_predicted_spans == 3
    assert metrics.strict_precision == 1 / 3
    assert metrics.compatibility_precision == 1.0
    refute Jason.encode!(metrics) =~ "Anna"
  end

  test "precision leaves empty denominators undefined and fails on invalid inputs" do
    {:ok, runtime} = Obscura.Profile.prepare(:fast)
    samples = [%{text: "Call 202-555-0188", spans: []}]

    assert {:ok, %{strict_precision: nil, total_predicted_spans: 0}} =
             RedactionCoverage.precision(samples, runtime, [:email])

    assert {:error, :analysis_failed} =
             RedactionCoverage.precision([%{text: <<255>>, spans: []}], runtime, [:email])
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

  defp measured_row(template, spans, items) do
    %{
      sample: %{template_id: template},
      expected: spans,
      predicted: [],
      latency_ms: 1.0,
      redaction_coverage: RedactionCoverage.score(spans, items)
    }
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
