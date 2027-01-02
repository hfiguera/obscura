Code.require_file("workload.exs", __DIR__)

defmodule MLXSoak do
  alias Obscura.Eval.Operational.{ResourceSampler, Statistics}
  import MLXWorkload

  @compile {:no_warn_undefined, EMLX}
  @warmup 10
  @cache_bytes 128 * 1024 * 1024

  def run([name, workers, seconds, output]) do
    profile = String.to_existing_atom(name)
    backend = String.to_existing_atom(System.fetch_env!("OBSCURA_REAL_MODEL_BACKEND"))
    workers = String.to_integer(workers)
    seconds = String.to_integer(seconds)
    true = profile in [:balanced, :accurate] and backend in [:emily, :emlx]
    true = workers in [1, 4] and seconds > 0
    extra = if backend == :emlx and workers == 4, do: [emlx_queues: 2], else: []
    {prep_us, models, opts} = prepare(profile, backend, extra)
    # This allocator setting is VM-wide. Every run owns its VM.
    if backend == :emlx, do: EMLX.set_cache_limit(@cache_bytes)

    if extra != [] do
      [pool] = opts[:profile].resources |> Map.values() |> Enum.map(& &1.emlx_pool) |> Enum.uniq()
      {_, {_, _}} = pool
    end

    {_, subset, selections} = corpus(profile)
    192 = length(subset)
    docs = for {_, row} <- subset, do: row.text
    expected = Enum.map(docs, fn text -> text |> redact(opts) |> fingerprint() end)
    corpus = Enum.zip(docs, expected) |> List.to_tuple()

    meta = %{
      backend: backend,
      profile: profile,
      workers: workers,
      duration_s: seconds,
      warmup_s: @warmup,
      models: models,
      selections: selections,
      documents: length(docs),
      input_sha256: hash(docs),
      output_sha256: hash(expected),
      redaction_sha256: hash(Enum.map(expected, &elem(&1, 0))),
      queues: extra[:emlx_queues] || :default,
      cache_limit: if(backend == :emlx, do: @cache_bytes),
      prepare_us: prep_us,
      elixir: System.version(),
      otp: System.otp_release(),
      schedulers: System.schedulers_online(),
      versions:
        Map.new([:nx, :bumblebee, :axon, backend], &{&1, to_string(Application.spec(&1, :vsn))})
    }

    IO.inspect({:warming, profile, workers, backend, meta.output_sha256})
    counters = :atomics.new(workers, [])
    parent = self()

    tasks =
      for i <- 1..workers do
        Task.async(fn ->
          offset = div((i - 1) * tuple_size(corpus), workers)
          loop(corpus, offset, opts, now() + @warmup * 1_000_000, nil, [], 0)
          :erlang.garbage_collect()
          send(parent, {:ready, self()})

          receive do
            {:run, deadline} -> loop(corpus, offset, opts, deadline, {counters, i}, [], 0)
          end
        end)
      end

    for %{pid: pid} <- tasks do
      receive do
        {:ready, ^pid} -> :ok
      end
    end

    :erlang.garbage_collect()
    reset(backend)
    first = sample(backend, counters, workers, 0)
    true = first.mlx.active > 0
    started = DateTime.utc_now()
    start = now()
    IO.puts("Starting #{profile} #{backend} #{workers}w at #{started}")
    for t <- tasks, do: send(t.pid, {:run, start + seconds * 1_000_000})

    samples =
      for i <- 1..seconds do
        Process.sleep(max(0, div(start + i * 1_000_000 - now() + 999, 1000)))
        row = sample(backend, counters, workers, now() - start)

        if rem(i, 60) == 0 or i == seconds do
          IO.inspect(
            {profile, backend, workers, i, Float.round(row.requests * 1_000_000 / row.at_us, 2),
             row.rss, row.mlx}
          )
        end

        row
      end

    results = Task.await_many(tasks, :infinity)
    elapsed = Enum.max(Enum.map(results, &elem(&1, 0))) - start
    {g1, w1, _} = :erlang.statistics(:garbage_collection)
    final = memory(backend)
    times = Enum.flat_map(results, &elem(&1, 1))
    count = length(times)
    ^count = completed(counters, workers)
    true = elapsed >= seconds * 1_000_000

    report =
      Map.merge(meta, %{
        started: started,
        elapsed_us: elapsed,
        requests: count,
        rps: count * 1_000_000 / elapsed,
        by_worker: Enum.map(results, fn {_, ts} -> length(ts) end),
        latency_us: Statistics.summarize(times),
        collections_per_request: (g1 - first.collections) / count,
        words_per_request: (w1 - first.words) / count,
        mlx: final,
        samples: [first | samples]
      })

    File.write!(output <> ".tmp", JSON.encode!(report) <> "\n")
    File.rename!(output <> ".tmp", output)
    IO.inspect({:complete, profile, backend, workers, report.rps, report.latency_us})
  end

  defp loop(corpus, index, opts, deadline, counter, times, count) do
    started = now()

    if started >= deadline do
      {started, times}
    else
      {text, expected} = elem(corpus, index)
      result = redact(text, opts)
      elapsed = now() - started
      if fingerprint(result) != expected, do: raise("redaction mismatch at sample #{index}")

      if counter do
        {ref, worker} = counter
        :atomics.put(ref, worker, count + 1)
      end

      loop(
        corpus,
        rem(index + 1, tuple_size(corpus)),
        opts,
        deadline,
        counter,
        [elapsed | times],
        count + 1
      )
    end
  end

  defp redact(text, opts) do
    {:ok, %{status: :ran} = result} = Obscura.redact(text, opts)
    result
  end

  defp fingerprint(%{text: text, items: items}) do
    spans =
      for i <- items,
          do:
            {i.entity, i.operator, i.source_byte_start, i.source_byte_end,
             i.replacement_byte_start, i.replacement_byte_end}

    {:crypto.hash(:sha256, text), hash(spans)}
  end

  defp sample(backend, counters, workers, elapsed) do
    requests = completed(counters, workers)
    {collections, words, _} = :erlang.statistics(:garbage_collection)
    data = ResourceSampler.capture()
    true = is_integer(data.rss_bytes)

    %{
      at_us: elapsed,
      requests: requests,
      collections: collections,
      words: words,
      rss: data.rss_bytes,
      beam: data.beam_memory.total,
      binary: data.beam_memory.binary,
      mlx: memory(backend)
    }
  end

  defp completed(counters, n), do: Enum.sum(for i <- 1..n, do: :atomics.get(counters, i))
  defp now, do: System.monotonic_time(:microsecond)
end

MLXSoak.run(System.argv())
