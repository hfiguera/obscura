# Hold the production worker protocol fixed to isolate the caller's input layout.
Code.require_file("../postal_location/workers/batch/watch.exs", __DIR__)
Code.require_file("profile_runner.exs", __DIR__)

defmodule CopyBatch do
  def run(path) do
    data = Jason.encode!(CodecProfile.release_sample())
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, workers: 1, offline: true)
    opts = [profile: runtime, include_text: false, telemetry: false]

    try do
      # A fresh calling task each time. Trace only after all untraced measurements.
      modes = [{Jason, :copy}, {JSON, :copy}, {Jason, :default}, {JSON, :default}]
      orders = [[0, 1, 3, 2], [1, 2, 0, 3], [2, 3, 1, 0], [3, 0, 2, 1]]

      results =
        for round <- 1..12 do
          order = Enum.at(orders, rem(round - 1, 4))

          for index <- order, into: %{} do
            {codec, mode} = Enum.at(modes, index)

            {:ok, texts} =
              if mode == :copy, do: CodecCopy.decode(codec, data), else: codec.decode(data)

            inputs = List.duplicate(texts, 5) |> List.flatten()

            CodecProfile.start_caller(Enum.take(texts, 128), :redact, opts)
            |> Task.await(:infinity)

            :erlang.garbage_collect(runtime.resources.spacy)
            start = fn -> CodecProfile.start_caller(inputs, :redact, opts) end
            %{values: {times, digest}, events: events} = BatchWatch.run(round > 8, start)
            960 = length(times)

            stats =
              if round <= 8 do
                %{
                  mean_us: Enum.sum(times) / length(times),
                  p95_us: Enum.at(Enum.sort(times), 911)
                }
              else
                major = Enum.count(events, &(hd(&1) == :gc_major_start))
                minor = Enum.count(events, &(hd(&1) == :gc_minor_start))
                true = 2 * (major + minor) == length(events)

                ns =
                  for [a, b] <- Enum.chunk_every(events, 2), reduce: 0 do
                    acc -> acc + List.last(b) - List.last(a)
                  end

                %{major: major, minor: minor, gc_ms: ns / 1_000_000}
              end

            hash = :crypto.hash(:sha256, digest) |> Base.encode16(case: :lower)
            {"#{inspect(codec)}_#{mode}", Map.put(stats, :output_sha256, hash)}
          end
        end

      %{failures: 0, workers: 1} = Obscura.Spacy.Serving.status(runtime.resources.spacy)
      File.write!(path, Jason.encode!(results, pretty: true) <> "\n")
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end
end

[output] = System.argv()
CopyBatch.run(output)
