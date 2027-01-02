# Run in a fresh VM for each variant. See run_soak.sh.
defmodule EfficientSoak do
  alias Obscura.Eval.Operational.Dataset
  alias Obscura.Internal.ResultText
  alias Obscura.Spacy.{Assets, Serving}

  def run(variant, workers, out, revision, seconds, warmup, interval) do
    sources = compile_runtime(variant, revision)
    {:ok, data} = Dataset.load(:generated_large_template_heldout)
    json = Jason.encode!(Enum.map(data.samples, & &1.text))
    texts = Jason.decode!(json)
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, workers: workers, offline: true)
    pool = runtime.resources.spacy
    opts = [profile: runtime, include_text: false, telemetry: false]

    try do
      check =
        Task.async(fn ->
          results = Enum.map(texts, &redact(&1, opts))

          %{
            output_sha256: sha(:erlang.term_to_binary(results, [:deterministic])),
            borrowed_outputs: Enum.count(results, &ResultText.borrowed?(&1.text))
          }
        end)
        |> Task.await(:infinity)

      {:ok, native} = Assets.sha256(Assets.paths([]).native_binary)

      meta =
        Map.merge(check, %{
          variant: variant,
          workers: workers,
          revision: revision,
          source_sha256: sources,
          input_sha256: sha(json),
          batch_bytes: byte_size(json),
          documents: length(texts),
          borrowed_inputs: Enum.count(texts, &ResultText.borrowed?/1),
          native_sha256: native,
          model_sha256: Serving.status(pool).model_sha256,
          elixir: System.version(),
          otp: System.otp_release(),
          schedulers: System.schedulers_online(),
          started: DateTime.utc_now(),
          warmup_s: warmup,
          duration_s: seconds
        })

      IO.inspect({variant, workers, check, meta.started})
      pids = worker_pids(pool)
      ^workers = length(pids)
      parent = self()
      docs = List.to_tuple(texts)

      callers =
        for i <- 1..workers do
          Task.async(fn ->
            offset = div((i - 1) * tuple_size(docs), workers)
            loop(docs, offset, opts, now() + warmup * 1_000_000, 0, %{})
            send(parent, {:ready, self()})

            receive do
              {:start, finish} -> loop(docs, offset, opts, finish, 0, %{})
            end
          end)
        end

      for %{pid: pid} <- callers do
        receive do
          {:ready, ^pid} -> :ok
        end
      end

      :erlang.garbage_collect()
      first = sample(pool, pids, 0)
      start = now()
      for t <- callers, do: send(t.pid, {:start, start + seconds * 1_000_000})

      rows =
        for s <- interval..seconds//interval do
          Process.sleep(max(div(start + s * 1_000_000 - now() + 999, 1000), 0))
          row = sample(pool, pids, s)

          if rem(s, 60) == 0 or s == seconds do
            IO.puts(
              "#{variant} #{workers}w #{s}s RSS KiB #{row.beam_kib} + #{row.native_kib}, VM collections #{row.gcs - first.gcs}"
            )
          end

          row
        end

      results = Task.await_many(callers, :infinity)
      elapsed = Enum.max(Enum.map(results, &elem(&1, 2))) - start
      count = Enum.sum(Enum.map(results, &elem(&1, 0)))

      hist =
        Enum.reduce(results, %{}, fn {_, h, _}, acc ->
          Map.merge(acc, h, fn _, a, b -> a + b end)
        end)
        |> Enum.sort()

      last = List.last(rows)
      ^seconds = last.seconds
      gc = trace_pass(docs, opts, pool, workers)

      %{workers: ^workers, busy: 0, failures: 0, sum_peak_worker_rss_bytes: peak} =
        Serving.status(pool)

      ^pids = worker_pids(pool)

      report =
        Map.merge(meta, %{
          requests: count,
          elapsed_us: elapsed,
          rps: count * 1_000_000 / elapsed,
          p50_us: quantile(hist, count, 0.50),
          p95_us: quantile(hist, count, 0.95),
          p99_us: quantile(hist, count, 0.99),
          gcs: last.gcs - first.gcs,
          reclaimed_words: last.words - first.words,
          trace: gc,
          native_lifetime_peaks_bytes: peak,
          samples: [first | rows]
        })

      File.write!(out, Jason.encode!(report, pretty: true))
      IO.inspect(Map.take(report, [:rps, :requests, :gcs, :p95_us, :trace]))
    after
      Serving.stop(pool)
    end
  end

  defp compile_runtime(variant, revision) do
    Code.put_compiler_option(:ignore_module_conflict, true)

    for path <-
          ~w(lib/obscura/spacy/serving.ex lib/obscura/anonymizer/engine.ex lib/obscura/vault/ets.ex lib/obscura/vault/memory.ex),
        into: %{} do
      source =
        case variant do
          "before" ->
            {body, 0} = System.cmd("git", ["show", revision <> ":" <> path])
            body

          "after" ->
            File.read!(path)
        end

      Code.compile_string(source, path)
      {path, sha(source)}
    end
  end

  defp sha(data), do: :crypto.hash(:sha256, data) |> Base.encode16()
  defp now, do: System.monotonic_time(:microsecond)

  defp redact(text, opts) do
    {:ok, %{status: :ran} = result} = Obscura.redact(text, opts)
    result
  end

  defp loop(docs, index, opts, finish, count, hist) do
    start = now()

    if start >= finish do
      {count, hist, start}
    else
      redact(elem(docs, index), opts)
      bucket = div(now() - start + 9, 10) * 10

      loop(
        docs,
        rem(index + 1, tuple_size(docs)),
        opts,
        finish,
        count + 1,
        Map.update(hist, bucket, 1, &(&1 + 1))
      )
    end
  end

  defp quantile([{_us, n} | rest], target) when n < target, do: quantile(rest, target - n)
  defp quantile([{us, _} | _], _), do: us
  defp quantile(hist, n, q), do: quantile(hist, ceil(n * q))

  defp worker_pids(pool) do
    for {_, slot} <- :sys.get_state(pool).slots do
      {:os_pid, pid} = Port.info(slot.port, :os_pid)
      pid
    end
    |> Enum.sort()
  end

  defp sample(pool, pids, seconds) do
    {gcs, words, _} = :erlang.statistics(:garbage_collection)
    %{failures: 0} = Serving.status(pool)
    memory = Map.new(:erlang.memory())
    beam = String.to_integer(System.pid())
    {output, 0} = System.cmd("ps", ["-o", "pid=,rss=", "-p", Enum.join([beam | pids], ",")])

    rss =
      output
      |> String.split()
      |> Enum.map(&String.to_integer/1)
      |> Enum.chunk_every(2)
      |> Map.new(fn [pid, kib] -> {pid, kib} end)

    %{
      seconds: seconds,
      beam_kib: Map.fetch!(rss, beam),
      native_kib: Enum.sum(Enum.map(pids, &Map.fetch!(rss, &1))),
      binary_bytes: memory.binary,
      total_bytes: memory.total,
      processes_used: memory.processes_used,
      gcs: gcs,
      words: words
    }
  end

  # Keep tracing outside the timed soak so its messages don't skew GC or throughput.
  defp trace_pass(docs, opts, pool, workers) do
    caller = self()

    tasks =
      for i <- 1..workers do
        Task.async(fn ->
          receive do
            :go ->
              for j <- 0..(tuple_size(docs) * 4 - 1), reduce: :ok do
                :ok ->
                  redact(
                    elem(
                      docs,
                      rem(j + div((i - 1) * tuple_size(docs), workers), tuple_size(docs))
                    ),
                    opts
                  )

                  :ok
              end

              send(caller, {:done, self()})

              receive do
                :stop -> :ok
              end
          end
        end)
      end

    pids = [pool | Enum.map(tasks, & &1.pid)]
    tracer = spawn_link(fn -> collect(pool, %{}, %{pool: empty(), callers: empty()}) end)

    for pid <- pids,
        do:
          :erlang.trace(pid, true, [:garbage_collection, :monotonic_timestamp, {:tracer, tracer}])

    for task <- tasks, do: send(task.pid, :go)

    for %{pid: pid} <- tasks do
      receive do
        {:done, ^pid} -> :ok
      end
    end

    for pid <- pids do
      :erlang.trace(pid, false, [:garbage_collection])
      ref = :erlang.trace_delivered(pid)

      receive do
        {:trace_delivered, ^pid, ^ref} -> :ok
      end
    end

    send(tracer, {:finish, self()})
    for task <- tasks, do: send(task.pid, :stop)
    Task.await_many(tasks, :infinity)

    receive do
      {:stats, stats} -> Map.put(stats, :requests, tuple_size(docs) * workers * 4)
    end
  end

  defp empty, do: %{major: 0, minor: 0, ns: 0}

  defp collect(pool, starts, stats) do
    receive do
      {:trace_ts, pid, event, _, ts} when event in [:gc_minor_start, :gc_major_start] ->
        collect(pool, Map.put(starts, pid, ts), stats)

      {:trace_ts, pid, event, _, ts} when event in [:gc_minor_end, :gc_major_end] ->
        role = if pid == pool, do: :pool, else: :callers
        type = if event == :gc_minor_end, do: :minor, else: :major
        delta = System.convert_time_unit(ts - Map.fetch!(starts, pid), :native, :nanosecond)

        updated =
          stats |> update_in([role, type], &(&1 + 1)) |> update_in([role, :ns], &(&1 + delta))

        collect(pool, Map.delete(starts, pid), updated)

      {:finish, caller} ->
        0 = map_size(starts)
        send(caller, {:stats, stats})
    end
  end
end

[variant, workers, out, revision, seconds, warmup, interval] = System.argv()

EfficientSoak.run(
  variant,
  String.to_integer(workers),
  out,
  revision,
  String.to_integer(seconds),
  String.to_integer(warmup),
  String.to_integer(interval)
)
