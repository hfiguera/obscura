defmodule Obscura.Eval.OperatorPrivacyTest do
  use ExUnit.Case, async: true

  alias Obscura.Eval.OperatorPrivacy

  test "the fixed matrix exercises each field operator, including inherited routes" do
    assert {:ok, runtime} = Obscura.Profile.prepare(:fast, offline: true)

    assert %{total: 240, passed: 240, failures: [], per_operator: metrics} =
             OperatorPrivacy.run(runtime)

    assert map_size(metrics) == 8
    assert Enum.all?(metrics, fn {_, counts} -> counts == %{total: 30, passed: 30} end)
    assert %{total: 96, passed: 96, failures: []} = OperatorPrivacy.supplied()
  end

  test "missing detections fail the benchmark without including source data in the report" do
    report = OperatorPrivacy.run(:regex_only)
    assert report.passed < report.total
    assert report.failed_checks.output > 0
    assert report.failed_checks.address_vault > 0
    encoded = Jason.encode!(report)

    for value <- ["Oak Street", "Denver", "123-45-6789", "alice@example.com", "<<", "$obscura"] do
      refute encoded =~ value
    end
  end
end
