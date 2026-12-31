defmodule Obscura.Internal.EntitiesTest do
  use ExUnit.Case, async: true

  alias Obscura.Analyzer.Options
  alias Obscura.CLI
  alias Obscura.Internal.Entities
  alias Obscura.Profile

  @identifiers ~w(email phone credit_card iban us_ssn ip_address domain url)a

  test "CLI parsing preserves every product alias and implementation profile" do
    for profile <-
          Profile.names() ++ Profile.experimental_names() ++ Profile.implementation_profiles() do
      assert CLI.profile!(Atom.to_string(profile)) == profile
      assert [_ | _] = CLI.analyzer_opts([], profile)[:entities]
      assert CLI.analyzer_opts([entities: [:email]], profile)[:entities] == [:email]
    end

    assert_raise Mix.Error, "Unknown profile.", fn -> CLI.profile!("unknown-profile") end
  end

  test "product profiles retain their ordered entity lists" do
    fast =
      Enum.sort(@identifiers ++ ~w(date_time location organization person street_address title)a)

    for profile <- Profile.names() do
      assert {:ok, %{supported_entities: ^fast}} = Profile.fetch(profile)
      assert CLI.analyzer_opts([], profile)[:entities] == fast
    end

    assert Entities.supported(:spacy_cpu) == fast -- [:organization]

    assert Entities.supported(:nlp) ==
             @identifiers ++ ~w(person organization location date_time nationality)a

    assert Entities.supported(:unknown) == []
  end

  test "analyzer defaults can be narrower than the CLI's model entity selection" do
    for profile <- [
          :real_ner,
          :ner_ortex_openmed_superclinical_small,
          :gliner_ortex,
          :privacy_filter_native,
          :hybrid_privacy_filter_native
        ] do
      assert {:ok, %{entities: @identifiers}} = Options.new(profile: profile)
      cli_opts = CLI.analyzer_opts([], profile)
      assert :person in cli_opts[:entities]
      assert {:ok, options} = Options.new(cli_opts)
      assert options.entities == cli_opts[:entities]
    end
  end
end
