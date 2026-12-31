Code.require_file("detach/ingest.exs", __DIR__)

defmodule PostalRedactionTiming do
  @moduledoc false

  def run do
    {measure_call, ingestion} =
      case System.argv() do
        ["analyze" | args] -> {&analyze/2, args}
        ["verify" | args] -> {&fingerprint/2, args}
        args -> {&redact/2, args}
      end

    data = IO.read(:stdio, :eof) |> Jason.decode!()
    {data, prep_ns} = PostalBatchInput.prepare(data, ingestion)
    {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(:fast)
    {:ok, %{supported_entities: ^entities}} = Obscura.Profile.fetch(:efficient)
    14 = length(entities)
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      jobs =
        for {name, profile} <- [fast: :fast, efficient: runtime], into: %{} do
          opts = [profile: profile, entities: entities, include_text: false, telemetry: false]

          {name,
           Map.new(data, fn {dataset, rows} -> {dataset, measure(rows, opts, measure_call)} end)}
        end

      IO.write(Jason.encode!(%{entities: entities, jobs: jobs, prep_ns: prep_ns}))
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  # Keep only timings on the caller heap. In particular, do not retain
  # a growing list of spans, original documents or replacement items.
  defp measure(rows, opts, measure_call) do
    Task.async(fn ->
      for [text, _] <- Enum.take(rows, 60), do: measure_call.(text, opts)
      for [text, _] <- rows, do: measure_call.(text, opts)
    end)
    |> Task.await(:infinity)
  end

  defp fingerprint(text, opts) do
    {:ok, %{status: :ran} = r} = Obscura.redact(text, opts)
    {:ok, a} = Obscura.analyze(text, opts)
    :crypto.hash(:sha256, :erlang.term_to_binary({a, r}, [:deterministic])) |> Base.encode16()
  end

  defp analyze(text, opts) do
    start = System.monotonic_time()
    {:ok, _results} = Obscura.analyze(text, opts)
    System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
  end

  defp redact(text, opts) do
    start = System.monotonic_time()
    {:ok, %{status: :ran}} = Obscura.redact(text, opts)
    System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
  end
end

PostalRedactionTiming.run()
