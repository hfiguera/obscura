defmodule Obscura.Eval.OperatorPrivacyTest do
  use ExUnit.Case, async: true

  alias Obscura.Eval.OperatorPrivacy

  test "the live matrix covers all field operators and generated postal formats" do
    assert {:ok, runtime} = Obscura.Profile.prepare(:fast, offline: true)

    assert %{total: 779, passed: 779, failures: [], per_operator: metrics, per_suite: suites} =
             OperatorPrivacy.run(runtime)

    assert suites.identifiers == %{total: 240, passed: 240}
    assert suites.postal == %{total: 360, passed: 360}
    assert suites.punctuation == %{total: 18, passed: 18}
    assert suites.wrapped == %{total: 32, passed: 32}
    assert suites.continuations == %{total: 88, passed: 88}
    assert suites.layouts == %{total: 41, passed: 41}
    assert map_size(metrics) == 9
    assert metrics.default == %{total: 157, passed: 157}
    assert metrics.inherited == %{total: 108, passed: 108}
    assert Enum.all?(metrics, fn {_, counts} -> counts.passed == counts.total end)

    assert %{total: 108, passed: 108, failures: [], per_suite: supplied} =
             OperatorPrivacy.supplied()

    assert supplied.policy_cuts == %{total: 12, passed: 12}
  end

  test "missing detections fail the benchmark without including source data in the report" do
    report = OperatorPrivacy.run(:regex_only)
    assert report.passed < report.total
    assert report.failed_checks.output > 0
    assert report.failed_checks.address_vault > 0
    assert report.per_suite.postal.passed < report.per_suite.postal.total
    assert report.per_suite.punctuation.passed == 0
    assert report.per_suite.wrapped.passed == 0

    assert report.per_suite.continuations.passed == 0
    assert report.per_suite.layouts.passed == 0

    formats =
      for %{suite: :postal} = failure <- report.failures,
          do: Map.take(failure, [:unit, :separator, :locality])

    assert MapSet.size(MapSet.new(formats)) == 72
    encoded = Jason.encode!(report)

    for value <- [
          "Oak Street",
          "France",
          "A12345678",
          "Jane Smith",
          "M5V 2T6",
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
