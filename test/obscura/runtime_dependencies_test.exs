defmodule Obscura.RuntimeDependenciesTest do
  use ExUnit.Case, async: true

  @manifest "priv/obscura/public_api.exs"
  @external_resource @manifest
  {manifest, _} = Code.eval_file(@manifest)
  @stable_tasks manifest.stable_mix_tasks

  test "runtime modules and stable Mix tasks do not call evaluation or fixture code" do
    dependencies =
      for module <- Application.spec(:obscura, :modules),
          runtime?(module),
          {target, function, arity} <- imports(module),
          tooling?(target),
          do: {module, target, function, arity}

    assert dependencies == []
  end

  defp runtime?(module) do
    module in @stable_tasks or
      (not tooling?(module) and
         not String.starts_with?(Atom.to_string(module), "Elixir.Mix.Tasks."))
  end

  defp tooling?(module) do
    module in [Obscura.Eval, Obscura.Fixtures] or
      String.starts_with?(Atom.to_string(module), [
        "Elixir.Obscura.Eval.",
        "Elixir.Obscura.Fixtures."
      ])
  end

  defp imports(module) do
    # Coverage replaces the loaded module and makes :code.which/1 return :cover_compiled.
    {^module, beam, _path} = :code.get_object_code(module)
    {:ok, {^module, [imports: imports]}} = :beam_lib.chunks(beam, [:imports])
    imports
  end
end
