defmodule PostalRedactionTiming do
  @moduledoc false

  def run do
    data = IO.read(:stdio, :eof) |> Jason.decode!()
    {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(:fast)
    {:ok, %{supported_entities: ^entities}} = Obscura.Profile.fetch(:efficient)
    14 = length(entities)
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      jobs =
        for {name, profile} <- [fast: :fast, efficient: runtime], into: %{} do
          opts = [profile: profile, entities: entities, include_text: false, telemetry: false]
          {name, Map.new(data, fn {dataset, rows} -> {dataset, measure(rows, opts)} end)}
        end

      IO.write(Jason.encode!(%{entities: entities, jobs: jobs}))
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  # Keep only timings on the caller heap. In particular, do not retain
  # a growing list of spans, original documents or replacement items.
  defp measure(rows, opts) do
    Task.async(fn ->
      for [text, _] <- Enum.take(rows, 60), do: redact(text, opts)
      for [text, _] <- rows, do: redact(text, opts)
    end)
    |> Task.await(:infinity)
  end

  defp redact(text, opts) do
    start = System.monotonic_time()
    {:ok, %{status: :ran}} = Obscura.redact(text, opts)
    System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
  end
end

PostalRedactionTiming.run()
