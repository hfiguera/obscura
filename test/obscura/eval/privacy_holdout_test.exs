Code.require_file("../../../eval/privacy_holdout/cases.exs", __DIR__)
Code.require_file("../../../eval/privacy_holdout/checks.exs", __DIR__)

defmodule Obscura.Eval.PrivacyHoldoutTest do
  use ExUnit.Case, async: true

  alias Obscura.Eval.PrivacyHoldout
  alias Obscura.Eval.PrivacyHoldout.Cases

  test "a development seed reproduces the matrix with independent UTF-8 byte annotations" do
    records = Cases.generate(119)
    assert Enum.count(records) == 352
    assert Enum.map(records, & &1.id) == Enum.to_list(0..351)

    assert Enum.frequencies_by(Enum.drop(records, 192), & &1.layout) ==
             %{
               number_break: 32,
               inline_unit: 32,
               unknown_suffix: 32,
               location_field: 32,
               unit_break: 32
             }

    assert records == Cases.generate(119)
    refute records == Cases.generate(120)

    for row <- records do
      assert binary_part(row.text, row.address_start, row.address_end - row.address_start) ==
               row.address

      assert binary_part(row.text, row.first, row.last - row.first) == row.secret
    end

    assert {:ok, runtime} = Obscura.Profile.prepare(:fast, offline: true)
    assert [] == Enum.reject(PrivacyHoldout.run(runtime, records), &(&1.failures == []))
  end

  test "a missing recognizer fails without including the inputs or replacements" do
    records = Cases.generate(712)
    failures = PrivacyHoldout.run(:regex_only, records)
    assert Enum.any?(failures, &(:independent in &1.failures))
    assert Enum.any?(failures, &(:address in &1.failures))
    json = Jason.encode!(failures)

    for row <- records do
      refute String.contains?(json, [row.address, row.secret, "<<", "[REDACTED]"])
    end
  end
end
