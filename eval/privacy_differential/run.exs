Code.require_file("cases.exs", __DIR__)

defmodule Obscura.Eval.PrivacyDifferential do
  @moduledoc false
  alias Obscura.Eval.PrivacyDifferential.Cases

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, context, opts) do
      send(opts.pid, {:read, context.entity, value})
      {:ok, "[FIELD]"}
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
      cases
      |> Enum.map(&[&1.id, &1.family, &1.text, &1.positions, &1.entities, &1.reader])
      |> Jason.encode!()
      |> then(&:crypto.hash(:sha256, &1))
      |> Base.encode16()

    header = %{
      "protocol" => "privacy_differential_v5",
      "profile" => name,
      "seed" => seed,
      "count" => length(cases),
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
      check_filters(cases, rows, count)
      check_readers(cases, options)
    end
  end

  defp options(opts, %{entities: nil}), do: opts
  defp options(opts, row), do: Keyword.put(opts, :entities, row.entities)

  # Do not grandfather missing coverage of new cases from the reference.
  # The email-only controls contain no email and must stay unchanged.
  defp check_filters(cases, rows, original_count) do
    for {row, {id, family, bits}} <- Enum.zip(cases, rows), id >= original_count do
      expected =
        if row.entities == [:email], do: 0, else: Integer.pow(2, 3 * length(row.positions)) - 1

      if bits != expected, do: Mix.raise("Unexpected coverage in #{family} case #{id}")
    end
  end

  # Output coverage cannot detect disclosure to a callback. The generator
  # supplies the independently chosen field values for this absolute check.
  defp check_readers(cases, options) do
    reader = %{type: :custom, module: Reader, options: %{pid: self()}}

    checks =
      for %{id: id, text: text, reader: %{entity: entity, values: values}} = row <- cases do
        ops = [operators: Map.put(%{street_address: %{type: :replace}}, entity, reader)]
        options = options(options, row)
        {:ok, spans} = Obscura.analyze(text, options)
        {:ok, _} = Obscura.redact(text, ops ++ options)
        assert_reader(id, entity, values)
        {:ok, _} = Obscura.redact(%{note: text}, ops ++ options)
        assert_reader(id, entity, values)
        {:ok, _} = Obscura.anonymize(text, spans, ops)
        assert_reader(id, entity, values)
        {:ok, [batch]} = Obscura.analyze_many([text], options)
        {:ok, _} = Obscura.anonymize(text, batch, ops)
        assert_reader(id, entity, values)
      end

    IO.puts("Callback isolation passed in #{length(checks)} cases across four workflows")
  end

  defp assert_reader(id, entity, values) do
    for value <- values do
      receive do
        {:read, ^entity, ^value} -> :ok
      after
        0 -> Mix.raise("Incorrect #{entity} read in case #{id}")
      end
    end

    receive do
      {:read, _, _} -> Mix.raise("Additional #{entity} read in case #{id}")
    after
      0 -> :ok
    end
  end

  defp measure(%{id: id, family: family, text: text, positions: positions} = row, opts) do
    opts = options(opts, row)
    {:ok, direct} = Obscura.redact(text, opts)
    {:ok, spans} = Obscura.analyze(text, opts)
    {:ok, staged} = Obscura.anonymize(text, spans)
    {:ok, [batch]} = Obscura.analyze_many([text], opts)
    {:ok, batched} = Obscura.anonymize(text, batch)

    {:ok, %{data: %{note: structured}}} = Obscura.redact(%{note: text}, opts)

    if structured != direct.text,
      do: Mix.raise("Structured redaction differs in #{family} case #{id}")

    results = [direct, staged, batched]

    if row.entities == [:email] and Enum.any?(results, &(&1.text != text)),
      do: Mix.raise("Excluded field changed in case #{id}")

    bits =
      for result <- results, i <- positions, reduce: 0 do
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
