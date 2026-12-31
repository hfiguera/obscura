defmodule Obscura.ReleaseMetadataTest do
  use ExUnit.Case, async: true

  @source_url "https://github.com/hfiguera/obscura"
  @security_url "#{@source_url}/security/advisories/new"

  test "project and package metadata point to the canonical repository" do
    project = Mix.Project.config()
    package = Keyword.fetch!(project, :package)

    assert project[:version] == "0.5.0"
    assert project[:docs][:source_ref] == System.get_env("OBSCURA_DOCS_SOURCE_REF", "v0.5.0")
    assert project[:source_url] == @source_url
    assert project[:homepage_url] == @source_url
    assert package[:links]["GitHub"] == @source_url
    assert package[:links]["Security"] == @security_url
    assert package[:licenses] == ["MIT"]
  end

  test "release documents and the stable API manifest agree with the package" do
    project = Mix.Project.config()
    version = project[:version]
    %{major: major, minor: minor} = Version.parse!(version)
    {manifest, _} = Code.eval_file("priv/obscura/public_api.exs")

    assert manifest.release_line == "#{major}.#{minor}.x"
    assert File.read!("README.md") =~ ~s({:obscura, "~> #{version}"})
    assert File.read!("CHANGELOG.md") =~ "## #{version}\n"
    assert File.read!("RELEASE_NOTES.md") =~ "# Obscura #{version}\n"
    assert "RELEASE_NOTES.md" in project[:docs][:extras]
  end

  test "the minor release documents both option and tooling migrations" do
    notes = File.read!("RELEASE_NOTES.md") |> String.split("# Obscura 0.4.0") |> hd()
    assert notes =~ "## Upgrade checklist"
    assert notes =~ "upgrading from 0.4.0"
    assert notes =~ "## Strict option validation"
    assert notes =~ "Keyword.merge"
    assert notes =~ "## Repository commands"
    assert File.read!("README.md") =~ "RELEASE_NOTES.md#upgrade-checklist"
  end

  test "package files include legal and security notices without repository-only assets" do
    files = Mix.Project.config() |> Keyword.fetch!(:package) |> Keyword.fetch!(:files)

    for required <- ~w(CHANGELOG.md RELEASE_NOTES.md LICENSE SECURITY.md THIRD_PARTY_NOTICES.md) do
      assert required in files
    end

    refute "eval" in files
    refute "fixtures" in files
    refute "tooling" in files
    refute "vendor" in files
  end
end
