defmodule Obscura.Test.TelemetryHandler do
  @moduledoc false

  def attach(events) do
    id = make_ref()
    :ok = :telemetry.attach_many(id, events, &__MODULE__.forward/4, self())
    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(id) end)
  end

  def forward(event, measurements, metadata, pid) do
    send(pid, {:telemetry, event, measurements, metadata})
  end
end
