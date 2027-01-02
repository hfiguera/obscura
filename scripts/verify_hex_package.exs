# Run outside the checkout so the consumer cannot see locally compiled tooling.
[package_dir | args] = System.argv()
package_dir = Path.expand(package_dir)

plug_deps =
  case args do
    [] -> []
    ["--with-plug"] -> [{:plug, "~> 1.16"}]
  end

for path <- ~w(tooling eval fixtures lib/obscura/eval lib/obscura/fixtures) do
  if File.exists?(Path.join(package_dir, path)) do
    raise "Unexpected repository files in the Hex package at #{path}"
  end
end

Mix.install([{:obscura, path: package_dir} | plug_deps])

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
{:ok, %{email: "[EMAIL]"}} = Obscura.Logger.redact_term(%{email: "contact@example.com"})

if plug_deps == [] do
  false = Code.ensure_loaded?(Plug.Conn)
  false = Code.ensure_loaded?(Plug.Conn.Status)

  ExUnit.Assertions.assert_raise(ArgumentError, ~r/requires Plug/, fn ->
    Obscura.Phoenix.Plug.init([])
  end)

  ExUnit.Assertions.assert_raise(ArgumentError, ~r/requires Plug/, fn ->
    Obscura.Phoenix.Plug.call(%{}, __obscura_phoenix_plug_initialized__: true)
  end)

  {:error, {:missing_optional_dependency, :plug}} = Obscura.Phoenix.Logger.start_link()
  IO.puts("Verified the base Hex package without Plug.")
else
  conn = Plug.Test.conn(:post, "/", %{"email" => "contact@example.com"})
  opts = Obscura.Phoenix.Plug.init(entities: [:email])
  redacted = Obscura.Phoenix.Plug.call(conn, opts)
  "contact@example.com" = redacted.params["email"]
  "[EMAIL]" = redacted.assigns.obscura_redacted.params["email"]
  {:ok, pid} = Obscura.Phoenix.Logger.start_link()
  :ok = GenServer.stop(pid)
  IO.puts("Verified the Hex package with Plug.")
end
