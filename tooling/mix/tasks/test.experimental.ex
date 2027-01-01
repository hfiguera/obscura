defmodule Mix.Tasks.Test.Experimental do
  use Mix.Task
  @shortdoc "Runs one explicitly selected experimental model suite"
  @moduledoc "Use `--suite NAME`. See the model validation guide for local prerequisites."

  alias Obscura.Eval.ModelSuites

  @impl true
  def run(args), do: ModelSuites.run(:experimental, args)
end
