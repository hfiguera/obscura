defmodule Obscura.Eval.DetectionErrorAnalysisTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Eval.{DetectionErrorAnalysis, Metrics, RedactionCoverage}

  test "reserves exact matches before offsets, wrong labels and misses" do
    gold = [span(:person, 0, 5), span(:person, 0, 3), span(:location, 6, 9), span(:phone, 10, 13)]
    predicted = [span(:person, 0, 3), span(:person, 2, 4), span(:organization, 6, 9)]
    report = score("ABCDE abc 123", gold, predicted, [item(0, 4), item(6, 9)])

    assert report.outcomes == %{
             exact: %{fully_covered: 1},
             offset_mismatch: %{partially_covered: 1},
             wrong_entity: %{fully_covered: 1},
             missed: %{exposed: 1}
           }

    assert report.per_entity.location.predicted_as == %{organization: 1}
    assert report.uncovered_bytes == 4
    assert report.unmatched_predictions == 0
  end

  test "distinguishes conflict suppression from recovery in the relaxed threshold pass" do
    gold = [span(:person, 1, 3), span(:location, 5, 7), span(:organization, 8, 11)]
    predicted = [hd(gold), span(:person, 0, 4)]
    report = score("abcd ef ghi", gold, predicted, [item(0, 4)], Enum.take(gold, 2))

    assert report.per_entity.person.evidence == %{conflict_filtered: %{fully_covered: 1}}
    assert report.per_entity.location.evidence == %{threshold_sensitive: %{exposed: 1}}
    refute Map.has_key?(report.per_entity.organization, :evidence)
    assert report.outcomes.offset_mismatch.fully_covered == 1
    assert report.outcomes.missed.exposed == 2
  end

  test "separates invalid checksums from short codes and unsupported IBAN countries" do
    gold = [
      span(:credit_card, 0, 16),
      span(:credit_card, 17, 20),
      span(:iban, 21, 43),
      span(:iban, 44, 66),
      span(:iban, 67, 91),
      span(:iban, 92, 98)
    ]

    text =
      "4111111111111112 123 GB00WEST12345698765432 ZZ00WEST12345698765432 ES0021000418450200051332 ES0012"

    report = score(text, gold, [], [])
    assert report.per_entity.credit_card.evidence.validator_rejected.exposed == 1
    assert report.per_entity.credit_card.gap_shapes.short_code.exposed == 1
    assert report.per_entity.iban.evidence.validator_rejected.exposed == 2
  end

  test "distinguishes invalid short card checksums from valid but ambiguous numbers" do
    gold = [span(:credit_card, 0, 12), span(:credit_card, 13, 25)]
    report = score("501800000008 060400000000", gold, [], [])
    assert report.per_entity.credit_card.evidence.validator_rejected.exposed == 1
    assert report.per_entity.credit_card.gap_shapes.invalid_luhn.exposed == 1
  end

  test "flags collapsed source labels without publishing arbitrary source metadata" do
    gold = [
      Map.put(span(:credit_card, 0, 3), :source_entity, "cvv"),
      Map.put(span(:iban, 4, 12), :source_entity, "swift_bic"),
      Map.put(span(:date_time, 13, 18), :source_entity, "time"),
      Map.put(span(:street_address, 19, 21), :source_entity, "sensitive_label")
    ]

    report = score("123 ABCDGB22 11:23 42", gold, [], [])
    assert report.per_entity.credit_card.evidence == %{mapped_cvv: %{exposed: 1}}
    assert report.per_entity.iban.evidence == %{mapped_swift_bic: %{exposed: 1}}
    assert report.per_entity.date_time.gap_shapes.clock.exposed == 1
    assert report.per_entity.date_time.evidence.mapped_time.exposed == 1
    assert report.per_entity.street_address.gap_shapes.digits_only.exposed == 1
    refute Jason.encode!(report) =~ "sensitive_label"
  end

  test "keeps duplicate annotations and unmatched predictions without double counting source bytes" do
    gold = List.duplicate(span(:person, 0, 5), 2) ++ [span(:age, 6, 8)]
    predicted = [hd(gold), span(:phone, 6, 8), span(:location, 8, 9)]
    report = score(" Zoë 23!", gold, predicted, [item(0, 5), item(6, 9)])

    assert report.outcomes.exact.fully_covered == 1
    assert report.outcomes.missed.fully_covered == 1
    assert report.outcomes.unsupported.fully_covered == 1
    assert report.per_entity.person.evidence.repeated_range.fully_covered == 2
    assert report.per_entity.person.evidence.edge_whitespace.fully_covered == 2
    assert report.per_entity.phone.unmatched.overlapping == 1
    assert report.per_entity.location.unmatched.unannotated == 1
    assert report.unmatched_predictions == 2
    assert report.annotated_bytes == 7
    assert report.replaced_bytes_outside_annotations == 1
  end

  test "matches the public analyzer and redactor across documents and emits counts only" do
    {:ok, runtime} = Obscura.Profile.prepare(:fast)
    text = "é canary@example.com"
    gold = [span(:email, 3, byte_size(text)), span(:canary, 0, 2)]
    sample = %{id: "canary", text: text, spans: gold}
    samples = [sample, sample, %{text: "", spans: []}]

    assert {:ok, report} = DetectionErrorAnalysis.run(samples, runtime)
    assert {:ok, predictions} = Obscura.analyze(text, profile: runtime)
    assert {:ok, coverage} = RedactionCoverage.run(samples, runtime)

    metrics =
      Metrics.score(gold, predictions, :fast,
        supported_entities: runtime.analyzer_options[:entities]
      )

    assert report.predictions == 2 * metrics.total_predicted_spans
    assert report.outcomes.exact.fully_covered == 2 * metrics.true_positives
    assert report.replaced_bytes == coverage.replaced_bytes
    assert report.documents_with_uncovered_pii == coverage.documents_with_uncovered_pii
    assert report.per_entity.other.uncovered_span_bytes == 4
    assert report.documents == 3
    refute Jason.encode!(report) =~ "canary"
    refute Jason.encode!(report) =~ "example.com"

    assert {:error, :observation_failed} =
             DetectionErrorAnalysis.run(samples ++ [%{text: <<255>>, spans: []}], runtime)
  end

  property "overlapping gold and replacement ranges conserve unique UTF-8 bytes" do
    ranges = list_of(tuple({integer(0..5), integer(1..6)}), max_length: 8)

    check all(a <- ranges, b <- ranges) do
      gold = Enum.map(a, fn {start, n} -> span(:person, 2 * start, 2 * (start + n)) end)
      items = Enum.map(b, fn {start, n} -> item(2 * start, 2 * (start + n)) end)
      report = score(String.duplicate("é", 11), gold, [], items)
      expected = positions(a)
      replaced = positions(b)

      assert report.annotated_bytes == 2 * MapSet.size(expected)
      assert report.uncovered_bytes == 2 * MapSet.size(MapSet.difference(expected, replaced))

      assert report.replaced_bytes_outside_annotations ==
               2 * MapSet.size(MapSet.difference(replaced, expected))
    end
  end

  defp positions(ranges) do
    for {start, n} <- ranges, i <- start..(start + n - 1), into: MapSet.new(), do: i
  end

  defp score(text, gold, candidates, items, relaxed \\ []) do
    supported = [
      :person,
      :organization,
      :location,
      :phone,
      :credit_card,
      :iban,
      :street_address,
      :date_time
    ]

    DetectionErrorAnalysis.score(%{text: text, spans: gold}, supported, %{
      candidates: candidates,
      items: items,
      relaxed: relaxed
    })
  end

  defp span(entity, first, last), do: %{entity: entity, byte_start: first, byte_end: last}

  defp item(first, last),
    do: %{operator: :replace, source_byte_start: first, source_byte_end: last}
end
