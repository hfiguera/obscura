defmodule IndependentPrivacy do
  @moduledoc false
  alias Obscura.Eval.Operational.Dataset
  alias Obscura.Eval.RedactionCoverage
  alias Obscura.Profile

  @selection "5191c1765337c894c629cf2922f60b4f51d76f8f5d442d15b03285ab838a3e66"
  @source "78680af45ca6b1175c502db2eec441933de7383f440fc0f0bae46a72be13c0c7"
  @main "0d324087a621bebbc9bfbee163bdcf0222695e37"
  @prior "c7061ec11150c92d2c8feb06eee727f2076198c9"
  @profiles [:fast, :efficient, :balanced, :accurate]

  defmodule Reader do
    @behaviour Obscura.Operator.Custom
    @impl true
    def apply(value, _context, opts) do
      unless String.contains?(opts.prefix, value),
        do: send(opts.pid, :escaped)

      {:ok, "[FIELD]"}
    end
  end

  def run(["prepare", file, path]) do
    input = File.read!(file)
    true = digest(input) == @source

    exclude =
      for name <- Dataset.names(),
          {:ok, data} = Dataset.load(name),
          row <- data.samples,
          into: MapSet.new(),
          do: normalized(row.text)

    groups =
      input
      |> Jason.decode!()
      |> Enum.map(fn row -> {Enum.join(row["tokenized_text"], " "), row} end)
      |> Enum.sort_by(fn {text, _} -> digest(text) end)
      |> Enum.reject(fn {text, _} -> MapSet.member?(exclude, normalized(text)) end)
      |> Enum.uniq_by(fn {text, _} -> normalized(text) end)
      |> Enum.group_by(fn {_, row} -> Enum.any?(row["ner"], &(List.last(&1) == "address")) end)

    rows =
      for group <- [true, false], {_, row} <- Enum.take(Map.fetch!(groups, group), 256), do: row

    true = length(rows) == 512
    selection = Jason.encode!(rows)
    true = digest(selection) == @selection
    File.write!(path, selection)
  end

  def run(["record", path, output]) do
    {sha, 0} = System.cmd("git", ["rev-parse", "HEAD"])
    true = String.trim(sha) in [@main, @prior]
    {id, rows} = load(path)

    profiles =
      for profile <- @profiles, into: %{} do
        ranges = with_profile(profile, fn opts -> Enum.map(rows, &measure(&1, opts)) end)
        {profile, ranges}
      end

    write(output, %{revision: String.trim(sha), corpus: id, profiles: profiles})
  end

  def run(["check", path, main, prior, output]) do
    {id, rows} = load(path)
    a = reference(main, id, @main)
    b = reference(prior, id, @prior)
    secrets = passports(rows)
    true = length(secrets) == 64

    results =
      for profile <- @profiles, into: %{} do
        key = Atom.to_string(profile)
        previous = Map.fetch!(b, key)
        baseline = Map.fetch!(a, key)
        true = length(previous) == 512 and length(baseline) == 512

        metrics =
          with_profile(profile, fn opts ->
            actual = Enum.map(rows, &measure(&1, opts))
            metrics = summarize(rows, actual, previous, baseline)
            failures = secrets |> Enum.with_index() |> Enum.count(&(not isolated?(&1, opts)))
            Map.put(metrics, :probe_failures, failures)
          end)

        IO.inspect({profile, metrics})
        {profile, metrics}
      end

    passed =
      Enum.all?(results, fn {_, m} ->
        m.lost_vs_main == 0 and m.lost_vs_prior == 0 and m.probe_failures == 0 and
          100 * (m.outside - m.previous_outside) <= m.bytes
      end)

    write(output, %{
      source: @source,
      corpus: id,
      main: @main,
      prior: @prior,
      documents: 512,
      probes_per_profile: 64,
      profiles: results,
      independent_checks_passed: passed
    })

    unless passed, do: Mix.raise("Independent release checks failed")
  end

  defp digest(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)
  defp normalized(text), do: text |> String.downcase() |> String.replace(~r/\s+/u, "")
  defp write(path, data), do: File.write!(path, Jason.encode!(data, pretty: true) <> "\n")

  defp reference(path, id, sha) do
    %{"revision" => ^sha, "corpus" => ^id, "profiles" => profiles} =
      File.read!(path) |> Jason.decode!()

    profiles
  end

  defp load(path) do
    input = File.read!(path)
    true = digest(input) == @selection
    rows = Enum.map(Jason.decode!(input), &convert/1)
    true = length(rows) == 512
    {digest(input), rows}
  end

  defp convert(%{"tokenized_text" => tokens, "ner" => labels}) do
    {offsets, _} =
      Enum.map_reduce(tokens, 0, fn token, start ->
        stop = start + byte_size(token)
        {{start, stop}, stop + 1}
      end)

    spans =
      for [first, last, label] <- labels do
        true = 0 <= first and first <= last and last < length(tokens)
        {start, _} = Enum.fetch!(offsets, first)
        {_, stop} = Enum.fetch!(offsets, last)
        true = start < stop
        %{byte_start: start, byte_end: stop, entity: label}
      end

    %{text: Enum.join(tokens, " "), spans: spans}
  end

  defp passports(rows) do
    for row <- Enum.sort_by(rows, &digest(&1.text)),
        span <- row.spans,
        span.entity == "passport number",
        uniq: true do
      binary_part(row.text, span.byte_start, span.byte_end - span.byte_start)
    end
    |> Enum.take(64)
  end

  defp with_profile(name, fun) do
    IO.puts("Scoring #{name}")
    {:ok, runtime} = Profile.prepare(name, offline: true, emily_fallback: :raise)

    try do
      fun.(profile: runtime, include_text: false, telemetry: false)
    after
      if runtime.resources[:spacy], do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  defp measure(row, opts) do
    {:ok, %{status: :ran, items: items}} = Obscura.redact(row.text, opts)
    Enum.map(items, fn %{operator: :replace} = i -> [i.source_byte_start, i.source_byte_end] end)
  end

  defp bytes(ranges) do
    for [a, b] <- ranges, i <- a..(b - 1), into: MapSet.new(), do: i
  end

  defp lost(gold, old, covered) do
    gold |> MapSet.intersection(bytes(old)) |> MapSet.difference(covered) |> MapSet.size()
  end

  defp summarize(rows, current, prior, main) do
    Enum.zip([rows, current, prior, main])
    |> Enum.map(fn {row, ranges, before, baseline} ->
      items =
        for [a, b] <- ranges, do: %{operator: :replace, source_byte_start: a, source_byte_end: b}

      counts = RedactionCoverage.score(row.spans, items)
      gold = bytes(Enum.map(row.spans, &[&1.byte_start, &1.byte_end]))
      covered = bytes(ranges)

      Map.merge(counts.total, %{
        bytes: byte_size(row.text),
        outside: counts.replaced_bytes_outside_annotations,
        previous_outside: MapSet.size(MapSet.difference(bytes(before), gold)),
        lost_vs_main: lost(gold, baseline, covered),
        lost_vs_prior: lost(gold, before, covered)
      })
    end)
    |> Enum.reduce(fn m, acc -> Map.merge(m, acc, fn _, x, y -> x + y end) end)
  end

  defp isolated?({secret, index}, opts) do
    {field, prefix, suffix} =
      if rem(index, 2) == 0,
        do: {:person, "Alex Rowan | Passport: ", "\n\n72 River Lane"},
        else: {:street_address, "Postal address: 72 River Lane; Passport: ", ""}

    text = prefix <> secret <> suffix
    start = byte_size(prefix)
    stop = start + byte_size(secret)
    {:ok, vault} = Obscura.Vault.Memory.start_link()

    try do
      ops = [
        %{type: :custom, module: Reader, options: %{pid: self(), prefix: prefix}},
        %{type: :mask, keep_last: 4},
        %{type: :pseudonymize, vault: vault}
      ]

      checks =
        for op <- ops do
          {:ok, result} = Obscura.redact(text, [operators: %{field => op}] ++ opts)
          # Only irreversible replacements may touch the independent value.
          protected =
            for i <- result.items,
                i.operator == :replace,
                do: [i.source_byte_start, i.source_byte_end]

          MapSet.subset?(bytes([[start, stop]]), bytes(protected))
        end

      receive do
        :escaped -> false
      after
        0 -> Enum.all?(checks)
      end
    after
      GenServer.stop(vault)
    end
  end
end

IndependentPrivacy.run(System.argv())
