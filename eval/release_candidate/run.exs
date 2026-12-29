defmodule ReleaseSample do
  @moduledoc false
  @digest "582bc2a9e2d88fedf688213a9e2677e94f44cf3b1e60b0e686c6259087d61a98"

  def run([input, output]) do
    data = File.read!(input)
    @digest = Base.encode16(:crypto.hash(:sha256, data), case: :lower)
    rows = Jason.decode!(data)
    {sha, 0} = System.cmd("git", ["rev-parse", "HEAD"])

    profiles = Map.new(Obscura.Profile.names(), &{&1, measure(&1, rows)})
    result = %{revision: String.trim(sha), sample: @digest, profiles: profiles}
    File.write!(output, Jason.encode!(result))
  end

  defp measure(profile, rows) do
    IO.puts("Measuring #{profile}")
    {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)

    try do
      if profile in [:balanced, :accurate] do
        for {_role, model} <- runtime.resources do
          %{actual_backend: :emily, actual_device: :gpu, fallback_occurred: false} =
            model.backend_metadata
        end
      end

      opts = [profile: runtime, include_text: false, telemetry: false]
      Enum.map(rows, fn [text, _] -> observe(text, opts) end)
    after
      if runtime.resources[:spacy], do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  defp observe(text, opts) do
    {:ok, spans} = Obscura.analyze(text, opts)
    {:ok, %{status: :ran, items: items}} = Obscura.redact(text, opts)

    predictions = Enum.map(spans, &[&1.entity, &1.byte_start, &1.byte_end])

    ranges =
      Enum.map(items, fn %{operator: :replace, source_byte_start: i, source_byte_end: j} ->
        [i, j]
      end)

    [predictions, ranges]
  end
end

ReleaseSample.run(System.argv())
