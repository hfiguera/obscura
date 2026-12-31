eval_dir = Path.expand("../tooling/obscura/eval", __DIR__)

# Compile the current scorer and its consumers together in the historical checkout.
helpers = Path.wildcard(Path.join(eval_dir, "metrics/*.ex"))
reports = ~w(metrics.ex redaction_coverage.ex detection_error_analysis.ex)
files = helpers ++ Enum.map(reports, &Path.join(eval_dir, &1))

{:ok, _, _} = Kernel.ParallelCompiler.require(files, return_diagnostics: true)
