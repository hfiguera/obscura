defmodule OperatorPrivacyBenchmark do
  alias Obscura.Eval.OperatorPrivacy
  alias Obscura.Profile

  def main(args) do
    {opts, []} = OptionParser.parse!(args, strict: [profile: :keep, output: :string])
    names = Keyword.get_values(opts, :profile)
    profiles = if names == [], do: Profile.names(), else: Enum.map(names, &profile!/1)
    supplied = OperatorPrivacy.supplied()
    IO.puts("supplied #{supplied.passed}/#{supplied.total} passed")
    results = Map.new(profiles, &{&1, run(&1)})
    {revision, 0} = System.cmd("git", ["rev-parse", "HEAD"])

    report = %{
      schema_version: 3,
      protocol: "operator_privacy_v3",
      source_revision: String.trim(revision),
      supplied: supplied,
      profiles: results
    }

    output = Keyword.get(opts, :output, "eval/reports/operator-privacy.json")
    File.mkdir_p!(Path.dirname(output))
    File.write!(output, Jason.encode!(report, pretty: true) <> "\n")
    IO.puts("Wrote #{output}")

    if Enum.any?([supplied | Map.values(results)], &(&1.passed != &1.total)),
      do: Mix.raise("Operator privacy checks failed")
  end

  defp profile!(name),
    do: Enum.find(Profile.names(), &(Atom.to_string(&1) == name)) || Mix.raise("Unknown profile")

  defp run(profile) do
    {:ok, runtime} = Profile.prepare(profile, offline: true, emily_fallback: :raise)

    try do
      result = OperatorPrivacy.run(runtime)
      IO.puts("#{profile} #{result.passed}/#{result.total} passed")

      for {suite, counts} <- result.per_suite do
        IO.puts("  #{suite} #{counts.passed}/#{counts.total} passed")
      end

      result
    after
      if runtime.resources[:spacy], do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end
end

OperatorPrivacyBenchmark.main(System.argv())
