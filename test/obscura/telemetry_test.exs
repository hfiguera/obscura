defmodule Obscura.TelemetryTest do
  use ExUnit.Case, async: false

  describe "redact/2 telemetry" do
    setup do
      events = [
        [:obscura, :analyze, :start],
        [:obscura, :analyze, :stop],
        [:obscura, :anonymize, :stop],
        [:obscura, :structured, :redact, :stop]
      ]

      id = make_ref()
      :ok = :telemetry.attach_many(id, events, &__MODULE__.record_event/4, self())
      on_exit(fn -> :telemetry.detach(id) end)
    end

    test "emits analysis and anonymization events by default" do
      assert {:ok, _} = Obscura.redact("jane@example.com", entities: [:email])
      assert_received {:event, [:obscura, :analyze, :start]}
      assert_received {:event, [:obscura, :analyze, :stop]}
      assert_received {:event, [:obscura, :anonymize, :stop]}
    end

    test "telemetry: false silences both stages on success and operator error" do
      opts = [entities: [:email], telemetry: false]
      assert {:ok, %{text: "[EMAIL]"}} = Obscura.redact("jane@example.com", opts)
      refute_received {:event, _}

      invalid = Keyword.put(opts, :operators, %{email: %{type: :invalid}})
      assert {:error, %Obscura.Anonymizer.Error{}} = Obscura.redact("jane@example.com", invalid)
      refute_received {:event, _}
    end

    test "telemetry: false silences structured leaves and whole-field operators" do
      input = %{contacts: ["jane@example.com"], note: "private"}

      assert {:ok, result} =
               Obscura.redact(input,
                 entities: [:email],
                 field_policies: %{note: {:operator, %{type: :redact}}},
                 telemetry: false
               )

      assert result.data == %{contacts: ["[EMAIL]"], note: ""}
      refute_received {:event, _}
    end
  end

  def record_event(event, _measurements, _metadata, pid) do
    if self() == pid, do: send(pid, {:event, event})
  end

  test "analyze emits telemetry without raw PII" do
    test_pid = self()
    handler_id = "obscura-test-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:obscura, :analyze, :stop],
      fn _event, _measurements, metadata, _config -> send(test_pid, {:metadata, metadata}) end,
      nil
    )

    assert {:ok, _results} = Obscura.analyze("Contact jane@example.com", entities: [:email])
    assert_receive {:metadata, metadata}
    refute Map.has_key?(metadata, :text)
    refute inspect(metadata) =~ "jane@example.com"

    :telemetry.detach(handler_id)
  end
end
