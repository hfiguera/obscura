defmodule Obscura.TelemetryPhase4Test do
  use ExUnit.Case, async: false

  alias Obscura.Recognizer.NER
  alias Obscura.Recognizer.NER.FakeServing
  alias Obscura.Test.TelemetryHandler

  test "NER telemetry omits raw text and model outputs" do
    event = [:obscura, :recognizer, :ner, :analyze, :stop]
    TelemetryHandler.attach([event])

    serving = FakeServing.new(%{"Alice" => [%{label: "PER", start: 0, end: 5, score: 0.9}]})

    assert {:ok, [_result]} =
             Obscura.analyze("Alice",
               entities: [:person],
               recognizers: [{NER, serving: serving}]
             )

    assert_receive {:telemetry, ^event, _measurements, metadata}

    refute Map.has_key?(metadata, :text)
    refute Map.has_key?(metadata, :value)
    refute Map.has_key?(metadata, :model_outputs)
    assert metadata.status == :ok
    assert metadata.backend == :fake
  end
end
