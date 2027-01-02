# Run outside the checkout so the consumer cannot see locally compiled tooling.
[package_dir] = System.argv()
package_dir = Path.expand(package_dir)

for path <- ~w(tooling eval fixtures lib/obscura/eval lib/obscura/fixtures) do
  if File.exists?(Path.join(package_dir, path)) do
    raise "Unexpected repository files in the Hex package at #{path}"
  end
end

Mix.install([{:obscura, path: package_dir}])

if Code.ensure_loaded?(Jason) do
  raise "The base Hex package must work without Jason"
end

{:ok, _} = Obscura.Capabilities.load()
{:ok, _} = Obscura.Capabilities.load_assets()

{manifest, _} = Code.eval_file(Path.join(package_dir, "priv/obscura/public_api.exs"))

tasks =
  manifest.stable_mix_tasks ++ manifest.experimental_mix_tasks ++ [Mix.Tasks.Obscura.Gen.Config]

modules = Application.spec(:obscura, :modules)

for task <- tasks do
  unless task in modules and Code.ensure_loaded?(task) and function_exported?(task, :run, 1) do
    raise "Missing packaged Mix task #{inspect(task)}"
  end
end

for module <- modules do
  case Module.split(module) do
    ["Obscura", namespace | _] when namespace in ["Eval", "Fixtures"] ->
      raise "Unexpected tooling module #{inspect(module)}"

    ["Mix", "Tasks" | _] ->
      unless module in tasks or module == Mix.Tasks.Obscura.Profile.Options do
        raise "Unexpected Mix module #{inspect(module)}"
      end

    _ ->
      :ok
  end
end

{:ok, [%{entity: :email}]} = Obscura.analyze("contact@example.com", entities: [:email])
{:ok, %{text: "Email [EMAIL]"}} = Obscura.redact("Email contact@example.com")
IO.puts("Verified Hex package contents, Mix tasks, analysis and redaction.")
