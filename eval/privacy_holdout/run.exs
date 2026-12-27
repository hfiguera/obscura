Code.require_file("cases.exs", __DIR__)
Code.require_file("checks.exs", __DIR__)

defmodule HoldoutRunner do
  alias Obscura.Eval.PrivacyHoldout
  alias Obscura.Profile

  @protocol "privacy_holdout_v1"

  def main(args) do
    {opts, []} =
      OptionParser.parse!(args,
        strict: [
          seed: :integer,
          output: :string,
          baseline: :string,
          profile: :keep,
          record: :boolean
        ]
      )

    seed = Keyword.get(opts, :seed, 80391)
    names = Keyword.get_values(opts, :profile)

    names =
      if names == [],
        do: Profile.names(),
        else:
          Enum.map(names, fn name ->
            Enum.find(Profile.names(), &(to_string(&1) == name)) || Mix.raise("Unknown profile")
          end)

    cases = PrivacyHoldout.Cases.generate(seed)

    digest =
      :crypto.hash(:sha256, :erlang.term_to_binary(cases, [:deterministic])) |> Base.encode16()

    base =
      if opts[:baseline] do
        report = File.read!(opts[:baseline]) |> Jason.decode!()

        if report["protocol"] != @protocol or report["corpus"] != digest,
          do: Mix.raise("Different holdout protocol or samples")

        report["profiles"]
      end

    profiles =
      Map.new(names, fn name ->
        previous = if base, do: Map.fetch!(base, to_string(name))["cases"]
        {name, run(name, cases, previous)}
      end)

    rev =
      System.get_env("OBSCURA_HOLDOUT_REVISION") ||
        elem(System.cmd("git", ["rev-parse", "HEAD"]), 0)

    report = %{
      protocol: @protocol,
      corpus: digest,
      seed: seed,
      source_revision: String.trim(rev),
      profiles: profiles
    }

    path = opts[:output] || "eval/reports/privacy-holdout.json"
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, Jason.encode!(report, pretty: true) <> "\n")

    if !opts[:record] and Enum.any?(profiles, fn {_, r} -> r.passed != r.total end),
      do: Mix.raise("Holdout checks failed")
  end

  defp run(name, cases, previous) do
    {:ok, runtime} = Profile.prepare(name, offline: true, emily_fallback: :raise)

    try do
      rows = PrivacyHoldout.run(runtime, cases)
      passed = Enum.count(rows, &(&1.failures == []))

      regressions =
        if previous do
          prior = Map.new(previous, &{&1["id"], &1["failures"]})

          for row <- rows,
              check <- row.failures,
              to_string(check) not in Map.fetch!(prior, row.id),
              do: %{id: row.id, check: check}
        end

      failures = Enum.frequencies(Enum.flat_map(rows, & &1.failures))
      IO.inspect({name, passed, length(rows), failures, if(regressions, do: length(regressions))})

      %{
        total: length(rows),
        passed: passed,
        failed_checks: failures,
        regressions: regressions,
        cases: rows
      }
    after
      if runtime.resources[:spacy], do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end
end

HoldoutRunner.main(System.argv())
