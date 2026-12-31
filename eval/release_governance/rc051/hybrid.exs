# Exercise the optional dependency in a consumer outside the development tree.
[unpacked] = System.argv()
Mix.install([{:obscura, path: Path.expand(unpacked)}, {:ex_phone_number, "~> 0.4.12"}])
~c"0.5.1" = Application.spec(:obscura, :vsn)

for profile <- [:fast, :efficient] do
  {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true)

  try do
    text = "Reach me on 02079460958"
    opts = [profile: runtime, entities: [:phone]]
    {:ok, []} = Obscura.analyze(text, opts)
    hybrid = [phone_parser: :hybrid] ++ opts
    {:ok, []} = Obscura.analyze(text, [phone_regions: ["US"]] ++ hybrid)

    {:ok, [%{entity: :phone, metadata: %{phone_region: "GB"}}]} =
      Obscura.analyze(text, [phone_regions: ["GB"]] ++ hybrid)

    IO.puts("#{profile} passed default and regional phone checks")
  after
    if profile == :efficient, do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
  end
end
