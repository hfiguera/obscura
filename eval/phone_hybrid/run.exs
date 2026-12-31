defmodule PhoneBenchmark do
  @moduledoc false
  alias Obscura.Eval.Operational.Dataset
  alias Obscura.Recognizer.Phone

  @entities ~w(person location email phone us_ssn credit_card ip_address date_time)a

  def run(["export", input]) do
    manifest = File.read!("eval/efficient/accuracy-selection.json") |> Jason.decode!()
    bytes = File.read!(input)
    expected = manifest["splits"]["heldout"]["prepared_sha256"]
    ^expected = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

    gretel =
      for row <- Jason.decode!(bytes) do
        labels =
          for %{"entity" => "phone", "byte_start" => a, "byte_end" => b} <- row["expected"],
              do: [a, b]

        [row["text"], labels]
      end

    others =
      for name <- Dataset.names(), into: %{} do
        {:ok, data} = Dataset.load(name)

        rows =
          for sample <- data.samples do
            labels = for %{entity: :phone} = s <- sample.spans, do: [s.byte_start, s.byte_end]
            [sample.text, labels]
          end

        {name, rows}
      end

    IO.write(Jason.encode!(Map.put(others, :gretel, gretel)))
  end

  def run([version]) when version in ["base", "hybrid"] do
    extra = if version == "hybrid", do: [phone_parser: :hybrid], else: []
    datasets = IO.read(:stdio, :eof) |> Jason.decode!()
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      results =
        for {name, rows} <- datasets, into: %{} do
          opts = [entities: @entities, include_text: false, telemetry: false] ++ extra
          direct = [profile: :deterministic_plus, requested_profile: :fast] ++ opts

          jobs = [
            phone: fn text -> Phone.analyze(text, direct) end,
            fast: analyzer(:fast, opts),
            efficient: analyzer(runtime, opts)
          ]

          {name, Map.new(jobs, fn {job, f} -> {job, measure(rows, f)} end)}
        end

      IO.write(Jason.encode!(results))
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  defp analyzer(profile, opts) do
    options = Keyword.put(opts, :profile, profile)

    fn text ->
      {:ok, found} = Obscura.analyze(text, options)
      found
    end
  end

  defp measure(rows, f) do
    for [text, _] <- Enum.take(rows, 40), do: f.(text)

    for [text, _] <- rows do
      start = System.monotonic_time()
      found = f.(text)
      ns = System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
      spans = for %{entity: :phone} = s <- found, do: [s.byte_start, s.byte_end]
      [ns, spans]
    end
  end
end

PhoneBenchmark.run(System.argv())
