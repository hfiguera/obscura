Code.require_file("../frozen_benchmark.exs", __DIR__)

alias Obscura.Eval.DetectionErrorAnalysis

FrozenBenchmark.run(
  System.argv(),
  "detection_error_analysis_v1",
  "eval/reports/detection-error-analysis.json",
  fn runtime, data, _opts ->
    IO.puts("Analyzing #{length(data.samples)} documents in #{data.name} with #{runtime.profile}")

    case DetectionErrorAnalysis.run(data.samples, runtime) do
      {:ok, result} -> result
      {:error, _} -> Mix.raise("Analysis failed for #{runtime.profile} on #{data.name}")
    end
  end
)
