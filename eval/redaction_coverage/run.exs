Code.require_file("../frozen_benchmark.exs", __DIR__)

defmodule RedactionCoverageBenchmark do
  @moduledoc false

  alias Obscura.Eval.RedactionCoverage

  def main(args) do
    FrozenBenchmark.run(
      args,
      "default_redaction_coverage_v1",
      "eval/reports/redaction-coverage.json",
      &measure_dataset/3,
      with_precision: :boolean
    )
  end

  defp measure_dataset(runtime, data, opts) do
    precision? = Keyword.get(opts, :with_precision, false)
    IO.puts("Redacting #{length(data.samples)} documents in #{data.name} with #{runtime.profile}")

    case RedactionCoverage.run(data.samples, runtime) do
      {:ok, result} ->
        common = Enum.map(data.selection["entity_policy"]["entities"], &String.to_existing_atom/1)
        IO.puts("#{runtime.profile} #{data.name} #{inspect(result.total)}")
        coverage = Map.put(result, :common_entities, RedactionCoverage.subset(result, common))

        if precision?, do: add_precision(coverage, runtime, data, common), else: coverage

      {:error, _reason} ->
        Mix.raise("Redaction failed for #{runtime.profile} on #{data.name}")
    end
  end

  defp add_precision(coverage, runtime, data, common) do
    case RedactionCoverage.precision(data.samples, runtime, common) do
      {:ok, metrics} -> Map.put(coverage, :common_precision, metrics)
      {:error, _reason} -> Mix.raise("Analysis failed for #{runtime.profile} on #{data.name}")
    end
  end
end

RedactionCoverageBenchmark.main(System.argv())
