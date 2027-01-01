defmodule Obscura.CIToolchainTest do
  use ExUnit.Case, async: true

  setup_all do
    versions = File.read!(".tool-versions")
    [_, otp] = Regex.run(~r/^erlang\s+([\d.]+)$/m, versions)
    [_, elixir, target] = Regex.run(~r/^elixir\s+([\d.]+)-otp-(\d+)$/m, versions)
    assert target == hd(String.split(otp, "."))
    {:ok, elixir: elixir, otp: otp}
  end

  for file <- ~w(ci.yml optional-compatibility.yml) do
    test "#{file} uses the development toolchain in its current lane", %{elixir: elixir, otp: otp} do
      entries = workflow_entries(unquote(file))
      assert [current] = Enum.filter(entries, &("lane: current" in &1))
      assert "elixir: #{elixir}" in current
      assert "otp: #{otp}" in current
      assert [setup] = setup_steps(entries)
      assert "elixir-version: ${{ matrix.elixir }}" in setup
      assert "otp-version: ${{ matrix.otp }}" in setup
    end
  end

  for file <- ~w(pages.yml model-validation.yml) do
    test "#{file} uses the development toolchain in every setup step", %{elixir: elixir, otp: otp} do
      steps = unquote(file) |> workflow_entries() |> setup_steps()
      assert steps != []

      for step <- steps do
        assert "elixir-version: #{elixir}" in step
        assert "otp-version: #{otp}" in step
      end
    end
  end

  test "Efficient checks include tagged tests outside the spaCy and profile directories" do
    lines = "efficient.yml" |> workflow_entries() |> List.flatten()
    assert "- 'test/**'" in lines
    assert "mix test.integration --profile efficient" in lines
  end

  test "the documented current lane matches the development toolchain", %{
    elixir: elixir,
    otp: otp
  } do
    assert File.read!("docs/ci-and-model-validation.md") =~ "| Current | #{elixir} | #{otp} |"
  end

  defp workflow_entries(file) do
    ".github/workflows/#{file}"
    |> File.read!()
    |> String.split(~r/^[ \t]*- +(?=(?:name|uses):)/m)
    |> Enum.map(fn entry -> entry |> String.split("\n") |> Enum.map(&String.trim/1) end)
  end

  defp setup_steps(entries) do
    Enum.filter(entries, fn entry ->
      Enum.any?(entry, &String.starts_with?(&1, "uses: erlef/setup-beam@"))
    end)
  end
end
