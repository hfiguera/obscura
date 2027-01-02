defmodule RedactionPerformance do
  @moduledoc false
  alias Obscura.Eval.Operational.{Dataset, ResourceSampler, Statistics}
  alias Obscura.Spacy.Serving

  @datasets [
    generated_large_template_heldout: 48,
    synth_dataset_v2_all: 108,
    nemotron_pii_test_subset_all: 36
  ]

  # Separate diagnostic so tracing never affects the comparison.
  def run([mode]) when mode in ["diagnose", "check"] do
    alias Obscura.Recognizer.{Address, Postal}
    opts = [profile: :deterministic_plus, include_text: false, telemetry: false]

    for size <- [1, 4, 8, 16, 32] do
      text = postal_input(15, size)
      spans = Address.analyze(text, opts)
      times = for _ <- 1..24, do: elem(:timer.tc(Address, :analyze, [text, opts]), 0)
      ranges = Enum.flat_map(spans, &Map.get(&1, :coverage, []))

      checks =
        if Code.ensure_loaded?(Postal) do
          mfa = {Postal, :classify_line, 3}
          1 = :erlang.trace_pattern(mfa, true, [:call_count])

          try do
            Address.analyze(text, opts)
            {:call_count, count} = :erlang.trace_info(mfa, :call_count)
            count
          after
            :erlang.trace_pattern(mfa, false, [:call_count])
          end
        end

      # Structural budget for CI. A faster run must not get credit for
      # skipping the neighboring identifiers or shortening a scan.
      distinct = length(Enum.uniq(ranges))

      if mode == "check" and
           (checks != 3 * size - 1 or length(spans) != size or distinct != 4 * size - 1) do
        Mix.raise("Unexpected line classifications or coverage for #{size} postal records")
      end

      IO.inspect(
        %{
          records: size,
          address_p50_us: Statistics.summarize(times).p50,
          line_checks: checks,
          ranges: length(ranges),
          distinct_ranges: distinct
        },
        width: 160
      )
    end
  end

  def run(["postal", output]) do
    {:ok, runtime} = Obscura.Profile.prepare(:fast, offline: true)
    {revision, 0} = System.cmd("git", ["rev-parse", "HEAD"])
    options = [profile: runtime, include_text: false, telemetry: false]
    mask = %{default: %{type: :mask, keep_last: 4}, us_ssn: %{type: :redact}}

    rows =
      for size <- [1, 16], mode <- [:default, :mask] do
        opts = if mode == :mask, do: Keyword.put(options, :operators, mask), else: options

        records = for i <- 1..32, do: postal_input(i, size)

        records
        |> measure(runtime, 1, opts, div(128, size))
        |> Map.merge(%{records_per_call: size, mode: mode})
      end

    File.write!(
      output,
      Jason.encode!(%{profile: :fast, revision: String.trim(revision), rows: rows}, pretty: true) <>
        "\n"
    )
  end

  def run([name, order, output]), do: benchmark(name, order, output, nil)
  def run([name, order, output, heldout]), do: benchmark(name, order, output, heldout)

  defp benchmark(name, order, output, heldout) do
    profile = Enum.find([:fast, :efficient, :balanced, :accurate], &(Atom.to_string(&1) == name))
    true = not is_nil(profile)

    levels =
      case order do
        "up" -> [1, 4]
        "down" -> [4, 1]
        "1" -> [1]
        "4" -> [4]
      end

    # A native pool rejects requests beyond its capacity. Use a separate
    # process at each concurrency so the pool matches the caller count.
    true = profile != :efficient or length(levels) == 1
    {revision, 0} = System.cmd("git", ["rev-parse", "HEAD"])
    texts = inputs()
    opts = [offline: true]
    opts = if profile == :efficient, do: Keyword.put(opts, :workers, hd(levels)), else: opts
    {:ok, runtime} = Obscura.Profile.prepare(profile, opts)

    try do
      backend = backend(runtime)
      rows = Enum.map(levels, &measure(texts, runtime, &1))

      report = %{
        revision: String.trim(revision),
        profile: profile,
        backend: backend,
        elixir: System.version(),
        otp: System.otp_release(),
        schedulers: System.schedulers_online(),
        documents: length(texts),
        input_bytes: Enum.sum(Enum.map(texts, &byte_size/1)),
        corpus: digest(Jason.encode!(texts)),
        rows: rows
      }

      report =
        if heldout do
          [1] = levels
          Map.put(report, :datasets, per_dataset(heldout, runtime))
        else
          report
        end

      File.write!(output, Jason.encode!(report, pretty: true) <> "\n")
    after
      if runtime.resources[:spacy], do: Serving.stop(runtime.resources.spacy)
    end
  end

  defp postal_input(i, size) do
    String.duplicate(
      """
      Address: #{i} Oak Street, Suite 7, Denver, CO 80203
      SSN: 123-45-6789
      Email: robin#{i}@example.org

      """,
      size
    )
  end

  defp digest(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

  defp inputs do
    # Sample the midpoint of each equal-count length stratum, then mix the
    # selections deterministically so each worker sees varied input sizes.
    for {name, count} <- @datasets, reduce: [] do
      acc ->
        {:ok, data} = Dataset.load(name)
        sample(data.samples, count) ++ acc
    end
    |> Enum.sort_by(&digest/1)
  end

  defp sample(samples, count) do
    sorted = Enum.sort_by(samples, &byte_size(&1.text))
    n = length(sorted)

    for i <- 0..(count - 1) do
      row = Enum.fetch!(sorted, div((2 * i + 1) * n, 2 * count))
      :binary.copy(row.text)
    end
  end

  # Measure each split separately after the standard release workload.
  defp per_dataset(heldout, runtime) do
    bytes = File.read!(heldout)
    manifest = File.read!("eval/efficient/accuracy-selection.json") |> Jason.decode!()
    true = digest(bytes) == manifest["splits"]["heldout"]["prepared_sha256"]
    gretel = Enum.map(Jason.decode!(bytes), &%{text: Map.fetch!(&1, "text")})

    for name <- Keyword.keys(@datasets) ++ [:gretel], into: %{} do
      samples =
        if name == :gretel do
          gretel
        else
          {:ok, data} = Dataset.load(name)
          data.samples
        end

      texts = sample(samples, 64) |> Enum.sort_by(&digest/1)
      row = measure(texts, runtime, 1)

      {name,
       %{
         corpus: digest(Jason.encode!(texts)),
         documents: length(texts),
         latency_us: row.latency_us
       }}
    end
  end

  defp backend(%{profile: :fast}), do: :beam

  defp backend(%{profile: :efficient, resources: %{spacy: server}}) do
    Serving.status(server) |> Map.take([:workers, :model, :model_sha256, :backend])
  end

  defp backend(runtime) do
    Map.new(runtime.resources, fn {role, serving} ->
      meta = serving.backend_metadata
      expected = System.get_env("OBSCURA_REAL_MODEL_BACKEND", "emlx")
      true = to_string(meta.actual_backend) == expected and to_string(meta.actual_device) == "gpu"
      false = meta.fallback_occurred
      {:hf, model, options} = serving.model_spec.model

      {role,
       %{model: model, revision: options[:revision], backend: meta.actual_backend, device: :gpu}}
    end)
  end

  defp measure(texts, runtime, callers) do
    opts = [profile: runtime, include_text: false, telemetry: false]

    repeats =
      case runtime.profile do
        :fast -> 40
        :efficient -> 5
        _ -> 1
      end

    measure(texts, runtime, callers, opts, repeats)
  end

  defp measure(texts, runtime, callers, opts, repeats) do
    inputs = List.duplicate(texts, repeats) |> List.flatten()
    workers = split(inputs, callers)
    execute(split(Enum.take(texts, 32), callers), opts)
    :erlang.garbage_collect()
    gpu = runtime.profile in [:balanced, :accurate]
    {:ok, sampler} = ResourceSampler.start_link(interval: 50, gpu: gpu)

    try do
      Process.sleep(60)
      {elapsed, batches} = :timer.tc(fn -> execute(workers, opts) end)
      stats = ResourceSampler.snapshot(sampler)
      true = stats.sample_count > 0
      times = Enum.flat_map(batches, & &1.times)
      true = length(times) == length(inputs)

      native =
        if runtime.profile == :efficient do
          %{workers: ^callers, failures: failures, sum_peak_worker_rss_bytes: bytes} =
            Serving.status(runtime.resources.spacy)

          true = failures in [0, %{}]
          bytes
        end

      row = %{
        callers: callers,
        elapsed_us: elapsed,
        latency_us: Statistics.summarize(times),
        requests_per_second: Statistics.throughput(length(times), elapsed / 1000),
        reductions_per_call: Enum.sum(Enum.map(batches, & &1.reductions)) / length(times),
        items: Enum.sum(Enum.map(batches, & &1.items)),
        samples: stats.sample_count,
        beam_bytes: stats.beam,
        rss_bytes: stats.os_rss,
        native_peak_bytes: native,
        gpu_peak_bytes: stats.gpu[:peak_bytes]
      }

      IO.inspect({runtime.profile, callers, row.latency_us, row.requests_per_second})
      row
    after
      GenServer.stop(sampler)
    end
  end

  defp split(texts, callers) do
    for index <- 0..(callers - 1), do: Enum.take_every(Enum.drop(texts, index), callers)
  end

  defp execute(workers, opts) do
    workers
    |> Enum.map(fn inputs -> Task.async(fn -> worker(inputs, opts) end) end)
    |> Task.await_many(:infinity)
  end

  defp worker(inputs, opts) do
    {:reductions, first} = Process.info(self(), :reductions)

    {times, count} =
      Enum.map_reduce(inputs, 0, fn text, count ->
        {us, result} = :timer.tc(Obscura, :redact, [text, opts])

        case result do
          {:ok, %{status: :ran, items: items}} -> {us, count + length(items)}
          _ -> raise "Redaction failed"
        end
      end)

    {:reductions, last} = Process.info(self(), :reductions)
    %{times: times, items: count, reductions: last - first}
  end
end

RedactionPerformance.run(System.argv())
