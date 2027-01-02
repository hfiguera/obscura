defmodule SharedScanning do
  @moduledoc false
  alias Obscura.Eval.Operational.Dataset

  def run(["export", input]) do
    bytes = File.read!(input)
    manifest = File.read!("eval/efficient/accuracy-selection.json") |> Jason.decode!()
    expected = manifest["splits"]["heldout"]["prepared_sha256"]
    ^expected = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

    gretel =
      for row <- Jason.decode!(bytes) do
        gold = for s <- row["expected"], do: [s["entity"], s["byte_start"], s["byte_end"]]
        [row["text"], gold]
      end

    others =
      for name <- Dataset.names(), into: %{} do
        {:ok, data} = Dataset.load(name, profile: :fast)

        rows =
          for sample <- data.samples do
            gold = for s <- sample.spans, do: [s.entity, s.byte_start, s.byte_end]
            [sample.text, gold]
          end

        {name, rows}
      end

    IO.write(Jason.encode!(Map.put(others, :gretel, gretel)))
  end

  def run(["measure"]) do
    data = IO.read(:stdio, :eof) |> Jason.decode!(strings: :copy)
    {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(:fast)
    {:ok, %{supported_entities: ^entities}} = Obscura.Profile.fetch(:efficient)
    14 = length(entities)
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      jobs =
        for {name, profile} <- [fast: :fast, efficient: runtime], into: %{} do
          opts = [profile: profile, entities: entities, include_text: false, telemetry: false]

          datasets =
            for {dataset, rows} <- data, into: %{} do
              {dataset, measure(rows, opts)}
            end

          {name, datasets}
        end

      IO.write(Jason.encode!(%{entities: entities, jobs: jobs}))
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  defp measure(rows, opts) do
    # Start each dataset with a fresh caller. Keep scoring off its heap.
    Task.async(fn ->
      for [text, _] <- Enum.take(rows, 60), do: analyze(text, opts)

      for [text, _] <- rows do
        start = System.monotonic_time()
        results = analyze(text, opts)
        ns = System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
        {ns, results}
      end
    end)
    |> Task.await(:infinity)
    |> Enum.map(fn {ns, results} ->
      full = :erlang.term_to_binary(results, [:deterministic])
      digest = :crypto.hash(:sha256, full) |> Base.encode16(case: :lower)
      spans = for s <- results, do: [s.entity, s.byte_start, s.byte_end]
      [ns, digest, spans]
    end)
  end

  defp analyze(text, opts) do
    {:ok, results} = Obscura.analyze(text, opts)
    results
  end
end

SharedScanning.run(System.argv())
