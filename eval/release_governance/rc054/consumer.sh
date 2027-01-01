#!/usr/bin/env bash
# Run once per Elixir version from the checkout, with Efficient installed.
set -euo pipefail
umask 077
archive=$(realpath "$1")
EXPECTED_SHA=$(shasum -a 256 "$archive" | cut -d' ' -f1)
export EXPECTED_SHA
work=$(mktemp -d)
cleanup() {
  if [[ -n ${server:-} ]]; then
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT
cd "$work"
export HEX_HOME="$work/hex" MIX_ENV=prod
unset HEX_OFFLINE HEX_MIRROR HEX_TRUSTED_MIRROR_URL MIX_BUILD_PATH MIX_DEPS_PATH
mkdir -p registry/tarballs test
cp "$archive" registry/tarballs/obscura-0.5.4.tar
openssl genrsa -out key.pem 2048 2>/dev/null
mix hex.registry build registry --name=release_check --private-key=key.pem
python3 -B - <<'PY' >server.log 2>&1 &
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os
os.chdir("registry")
with ThreadingHTTPServer(("127.0.0.1", 0), SimpleHTTPRequestHandler) as server:
    Path("../port").write_text(str(server.server_port))
    server.serve_forever()
PY
server=$!
for _ in {1..100}; do [[ -s port ]] && break; sleep 0.1; done
mix hex.repo add release_check "http://127.0.0.1:$(cat port)" --public-key=registry/public_key
cat > mix.exs <<'EX'
defmodule Consumer.MixProject do
  use Mix.Project
  def project do
    [app: :consumer, version: "0.1.0",
     deps: [{:obscura, "== 0.5.4", repo: "release_check"}]]
  end
end
EX
echo 'ExUnit.start()' >test/test_helper.exs
cat > test/consumer_test.exs <<'EX'
defmodule ConsumerTest do
  use ExUnit.Case
  doctest Obscura

  test "consumer gets the strict API and only the packaged runtime" do
    assert Application.spec(:obscura, :vsn) |> to_string() == "0.5.4"
    refute Code.ensure_loaded?(Nx)
    refute Code.ensure_loaded?(Bumblebee)
    refute Code.ensure_loaded?(ExPhoneNumber)
    assert {:ok, [%{text: "josé@bücher.de"}]} =
             Obscura.analyze("josé@bücher.de", entities: [:email])
    assert {:error, {:missing_optional_dependency, :ex_phone_number}} =
             Obscura.analyze("Call 02079460958", profile: :fast, phone_parser: :hybrid)
    for path <- ~w(tooling eval fixtures lib/obscura/eval lib/obscura/fixtures) do
      refute File.exists?(Path.join("deps/obscura", path))
    end
    {manifest, _} = Code.eval_file("deps/obscura/priv/obscura/public_api.exs")
    for module <- manifest.stable_mix_tasks ++ manifest.experimental_mix_tasks do
      assert Code.ensure_loaded?(module) and function_exported?(module, :run, 1)
    end
    data = %{custom: "synthetic"}
    assert {:error, %Obscura.ConfigurationError{code: :unknown_option}} =
             Obscura.redact(data, field_policy: %{custom: :drop})
    assert {:error, %Obscura.ConfigurationError{code: :duplicate_option}} =
             Obscura.redact(data, telemetry: true, telemetry: false)
    assert {:ok, %{data: redacted}} = Obscura.redact(data, field_policies: %{custom: :drop})
    assert redacted == %{}
  end

  test "the installed package selects only the value under the required label" do
    rule = Obscura.Recognizer.PatternDefinition.new!(
      name: :staff, entity: :employee_id, context: ["employee ID"],
      context_policy: [require_label: true],
      patterns: [%{name: :id, regex: ~r/HR-(?<id>[0-9]{6})\b/, capture: "id", score: 0.95}])
    assert {:ok, result} = Obscura.redact("Employee ID: HR-483921, order: HR-672184",
      entities: [:employee_id], recognizers: [rule])
    assert result.text == "Employee ID: HR-[REDACTED], order: HR-672184"
  end

  test "Efficient redacts a custom account alongside an email and keeps Friday" do
    assert {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)
    on_exit(fn -> if Process.alive?(runtime.resources.spacy), do: Obscura.Spacy.Serving.stop(runtime.resources.spacy) end)
    account = Obscura.Recognizer.PatternDefinition.new!(
      name: :internal_account, entity: :account,
      patterns: [%{name: :account_id, regex: ~r/\bAB-[0-9]{2}-[0-9]{5}\b/, score: 0.99}])
    {:ok, profile} = Obscura.Profile.fetch(:efficient)
    opts = [profile: runtime, entities: [:account | List.delete(profile.supported_entities, :date_time)],
            recognizers: [account], operators: %{account: %{type: :replace, value: "[ACCOUNT]"},
                                                 email: %{type: :replace, value: "[EMAIL]"}}]
    assert {:ok, result} =
             Obscura.redact("Please contact jane@example.com about AB-24-10293 on Friday.", opts)
    assert result.text == "Please contact [EMAIL] about [ACCOUNT] on Friday."
    assert Enum.map(result.items, & &1.entity) == [:email, :account]
  end
end
EX
elixir --version
mix deps.get
mix run --no-compile --no-start -e '
lock = Mix.Dep.Lock.read()
{:hex, :obscura, "0.5.4", _, _, _, "release_check", sha} = lock.obscura
true = sha == System.fetch_env!("EXPECTED_SHA")
IO.puts("Installed SHA-256 #{sha}")'
mix compile --warnings-as-errors
output=$(printf 'Email jane@example.com' | mix obscura.redact --stdin --stdout)
[[ "$output" == "Email [EMAIL]" ]]
echo "Production compile and CLI passed"
MIX_ENV=test mix test --warnings-as-errors
