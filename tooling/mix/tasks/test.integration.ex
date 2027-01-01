defmodule Mix.Tasks.Test.Integration do
  use Mix.Task
  @shortdoc "Runs offline Efficient and NER integration tests"
  @moduledoc "Run both suites or select one with `--profile efficient` or `--profile ner`."

  alias Obscura.Eval.ModelSuites

  @impl true
  def run(args), do: ModelSuites.run(:integration, args)
end
