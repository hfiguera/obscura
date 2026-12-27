defmodule Obscura.Eval.OperatorPrivacyTest do
  use ExUnit.Case, async: true

  alias Obscura.Eval.OperatorPrivacy

  test "the live matrix covers all field operators and generated postal formats" do
    assert {:ok, runtime} = Obscura.Profile.prepare(:fast, offline: true)

    assert %{total: 600, passed: 600, failures: [], per_operator: metrics, per_suite: suites} =
             OperatorPrivacy.run(runtime)

    assert suites.identifiers == %{total: 240, passed: 240}
    assert suites.postal == %{total: 360, passed: 360}
    assert map_size(metrics) == 9
    assert metrics.default == %{total: 72, passed: 72}
    assert metrics.inherited == %{total: 102, passed: 102}
    assert Enum.all?(metrics, fn {_, counts} -> counts.passed == counts.total end)
    assert %{total: 96, passed: 96, failures: []} = OperatorPrivacy.supplied()
  end

  test "missing detections fail the benchmark without including source data in the report" do
    report = OperatorPrivacy.run(:regex_only)
    assert report.passed < report.total
    assert report.failed_checks.output > 0
    assert report.failed_checks.address_vault > 0
    assert report.per_suite.postal.passed < report.per_suite.postal.total

    formats =
      for %{suite: :postal} = failure <- report.failures,
          do: Map.take(failure, [:unit, :separator, :locality])

    assert MapSet.size(MapSet.new(formats)) == 72
    encoded = Jason.encode!(report)

    for value <- [
          "Oak Street",
          "Denver",
          "Lima",
          "80202",
          "#405",
          "123-45-6789",
          "alice@example.com",
          "<<",
          "$obscura"
        ] do
      refute encoded =~ value
    end
  end
end
