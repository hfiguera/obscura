Code.require_file("cases.exs", __DIR__)

defmodule Obscura.Eval.PrivacyDifferential do
  @moduledoc false
  alias Obscura.Eval.PrivacyDifferential.Cases

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, opts) do
      send(opts.pid, {:location_read, value})
      {:ok, "[LOCATION]"}
    end
  end

  def run(args) do
    {opts, []} =
      OptionParser.parse!(args,
        strict: [
          record: :string,
          baseline: :string,
          seed: :integer,
          count: :integer,
          profile: :string
        ]
      )

    name = opts[:profile] || "fast"

    profile =
      Enum.find(Obscura.Profile.names(), &(to_string(&1) == name)) || Mix.raise("Unknown profile")

    seed = opts[:seed] || 17039
    count = opts[:count] || 2048
    if count < 8, do: Mix.raise("Need at least one case per family")
    cases = Cases.generate(seed, count)

    digest =
      :crypto.hash(:sha256, Jason.encode!(Enum.map(cases, &Tuple.to_list/1))) |> Base.encode16()

    header = %{
      "protocol" => "privacy_differential_v1",
      "profile" => name,
      "seed" => seed,
      "count" => count,
      "corpus" => digest
    }

    {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)
    options = [profile: runtime, include_text: false, telemetry: false]
    rows = Enum.map(cases, &measure(&1, options))

    if path = opts[:record] do
      {revision, 0} = System.cmd("git", ["rev-parse", "HEAD"])
      # Store one bit per annotated byte. Identical rows share a key.
      masks =
        Enum.group_by(rows, fn {_, _, bits} -> Integer.to_string(bits, 16) end, &elem(&1, 0))

      report = Map.merge(header, %{"revision" => String.trim(revision), "masks" => masks})
      File.write!(path, Jason.encode!(report) <> "\n")
    else
      path = opts[:baseline] || Path.join(__DIR__, "main.json")
      compare(rows, header, File.read!(path) |> Jason.decode!())
      check_readers(cases, options)
    end
  end

  # Output coverage cannot detect disclosure to a callback. The generator
  # supplies the independently chosen city for this absolute check.
  defp check_readers(cases, options) do
    reader = %{type: :custom, module: Reader, options: %{pid: self()}}
    ops = [operators: %{street_address: %{type: :replace}, location: reader}]

    for {id, :mixed, text, _, city} <- cases do
      {:ok, spans} = Obscura.analyze(text, options)
      {:ok, _} = Obscura.redact(text, ops ++ options)
      assert_reader(id, city)
      {:ok, _} = Obscura.anonymize(text, spans, ops)
      assert_reader(id, city)
    end

    IO.puts("Location callback isolation passed")
  end

  defp assert_reader(id, city) do
    receive do
      {:location_read, ^city} -> :ok
    after
      0 -> Mix.raise("Missing location read in case #{id}")
    end

    receive do
      {:location_read, _} -> Mix.raise("Additional location read in case #{id}")
    after
      0 -> :ok
    end
  end

  defp measure({id, family, text, positions, _}, opts) do
    {:ok, direct} = Obscura.redact(text, opts)
    {:ok, spans} = Obscura.analyze(text, opts)
    {:ok, staged} = Obscura.anonymize(text, spans)
    {:ok, [batch]} = Obscura.analyze_many([text], opts)
    {:ok, batched} = Obscura.anonymize(text, batch)

    bits =
      for result <- [direct, staged, batched], i <- positions, reduce: 0 do
        acc ->
          covered =
            Enum.any?(result.items, &(&1.source_byte_start <= i and i < &1.source_byte_end))

          2 * acc + if(covered, do: 1, else: 0)
      end

    {id, family, bits}
  end

  defp compare(rows, header, reference) do
    if Map.take(reference, Map.keys(header)) != header,
      do: Mix.raise("Differential corpus or profile mismatch")

    pairs =
      for {mask, ids} <- Map.fetch!(reference, "masks"),
          id <- ids,
          do: {id, String.to_integer(mask, 16)}

    baseline = Map.new(pairs)

    if length(pairs) != length(rows) or map_size(baseline) != length(rows),
      do: Mix.raise("Incomplete differential baseline")

    losses =
      for {id, family, bits} <- rows,
          expected = Map.fetch!(baseline, id),
          Bitwise.band(bits, expected) != expected,
          do: {id, family}

    IO.puts(
      "#{header["profile"]} vs #{reference["revision"]}: #{length(losses)} regressions in #{length(rows)} cases"
    )

    if losses != [],
      do: Mix.raise("Previously protected bytes exposed in #{inspect(Enum.take(losses, 10))}")
  end
end

Obscura.Eval.PrivacyDifferential.run(System.argv())
