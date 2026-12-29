defmodule Obscura.Vault.TelemetryTest do
  use ExUnit.Case, async: false

  alias Obscura.Test.TelemetryHandler
  alias Obscura.Vault
  alias Obscura.Vault.Memory

  test "vault telemetry omits raw values" do
    event = [:obscura, :vault, :token, :stop]
    TelemetryHandler.attach([event])

    assert {:ok, vault} = Memory.start_link()
    assert {:ok, _token} = Vault.get_or_create(vault, :email, "jane@example.com")
    assert_receive {:telemetry, ^event, _measurements, metadata}
    refute inspect(metadata) =~ "jane@example.com"
  end
end
