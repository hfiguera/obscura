Code.require_file("copy.exs", __DIR__)

# Capture real worker lines in memory only. Keep tracing out of timed runs.
defmodule CodecReplay do
  alias Obscura.Spacy.Assets

  def run(path, mode) do
    bytes = File.read!(".cache/efficient/gretel/heldout.json")
    manifest = File.read!("eval/efficient/accuracy-selection.json") |> Jason.decode!()

    true =
      Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) ==
        manifest["splits"]["heldout"]["prepared_sha256"]

    texts = Enum.map(Jason.decode!(bytes), &:binary.copy(&1["text"]))
    replies = capture(texts)

    cases =
      case mode do
        [] ->
          {:ok, export} = Obscura.Eval.PredictionExport.run(profile: :fast, limit: 500)

          [
            {:request, texts, 30},
            {:reply, replies, 6},
            {:jsonl, export.rows, 100},
            {:dataset, [bytes], 3}
          ]

        ["copy"] ->
          for input <- [bytes | replies] do
            {:ok, reference} = Jason.decode(input)

            for codec <- [Jason, JSON] do
              {:ok, ^reference} = CodecCopy.decode(codec, input)
            end
          end

          [
            {:reply, replies, 6},
            {:copy_reply, replies, 6},
            {:default_dataset, [bytes], 3},
            {:copy_dataset, [bytes], 3}
          ]
      end

    results =
      for {kind, samples, reps} <- cases, into: %{} do
        Enum.each(samples, fn item ->
          true = comparable(kind, Jason, item) === comparable(kind, JSON, item)
        end)

        times =
          for round <- 1..12 do
            order = if rem(round, 2) == 1, do: [Jason, JSON], else: [JSON, Jason]

            for codec <- order, into: %{} do
              us =
                Task.async(fn ->
                  pass(samples, kind, codec)
                  :erlang.garbage_collect()

                  {us, :ok} =
                    :timer.tc(fn ->
                      Enum.each(1..reps, fn _ -> pass(samples, kind, codec) end)
                    end)

                  us / (length(samples) * reps)
                end)
                |> Task.await(:infinity)

              {inspect(codec), us}
            end
          end

        allocations =
          for codec <- [Jason, JSON], into: %{} do
            {inspect(codec), allocated(samples, kind, codec)}
          end

        {kind,
         %{
           count: length(samples),
           reps: reps,
           us_per_operation: times,
           heap_bytes_per_operation: allocations
         }}
      end

    summary = %{
      cases: results,
      input_bytes: byte_size(bytes),
      average_request_bytes: mean_size(Enum.map(texts, &operation(:request, Jason, &1))),
      average_reply_bytes: mean_size(replies),
      texts_referencing_full_input:
        for codec <- [Jason, JSON], into: %{} do
          rows = codec.decode!(bytes)

          count =
            Enum.count(rows, fn %{"text" => s} ->
              :binary.referenced_byte_size(s) == byte_size(bytes)
            end)

          {inspect(codec), count}
        end
    }

    summary =
      if mode == ["copy"] do
        retained =
          for {label, kind} <- [default: :default_dataset, copy: :copy_dataset],
              into: %{} do
            by_codec =
              for codec <- [Jason, JSON], into: %{} do
                {:ok, rows} = operation(kind, codec, bytes)
                # Only pass texts to the new process. Report each backing binary once.
                texts = Enum.map(rows, &Map.fetch!(&1, "text"))
                input_size = byte_size(bytes)

                task =
                  Task.async(fn ->
                    :erlang.garbage_collect()
                    {:memory, heap} = Process.info(self(), :memory)
                    {:binary, binaries} = Process.info(self(), :binary)
                    unique = Enum.uniq_by(binaries, &elem(&1, 0))

                    %{
                      process_bytes: heap,
                      off_heap_binary_bytes: Enum.sum(Enum.map(unique, &elem(&1, 1))),
                      shared_texts:
                        Enum.count(texts, &(:binary.referenced_byte_size(&1) == input_size))
                    }
                  end)

                {inspect(codec), Task.await(task, :infinity)}
              end

            {label, by_codec}
          end

        Map.put(summary, :retained_texts, retained)
      else
        summary
      end

    File.write!(path, Jason.encode!(summary, pretty: true) <> "\n")
  end

  defp mean_size(list), do: Enum.sum(Enum.map(list, &IO.iodata_length/1)) / length(list)

  defp capture(texts) do
    {:ok, assets} = Assets.validate([])

    port =
      Port.open({:spawn_executable, Path.expand(assets.native_binary)}, [
        :binary,
        :exit_status,
        {:line, 8_388_608},
        {:args, [Path.expand(assets.model_dir)]},
        {:env,
         Enum.map(
           ~w(VECLIB_MAXIMUM_THREADS OPENBLAS_NUM_THREADS OPENBLAS_DEFAULT_NUM_THREADS OMP_NUM_THREADS),
           &{to_charlist(&1), ~c"1"}
         )}
      ])

    try do
      %{"ready" => true} = JSON.decode!(line(port))

      for text <- texts do
        true = Port.command(port, [operation(:request, JSON, text), "\n"])
        response = line(port)
        %{"predictions" => _} = JSON.decode!(response)
        response
      end
    after
      Port.close(port)
    end
  end

  defp line(port) do
    receive do
      {^port, {:data, {:eol, line}}} -> line
      {^port, _} -> raise "worker failed"
    after
      30_000 -> raise "worker timeout"
    end
  end

  defp pass(samples, kind, codec) do
    Enum.each(samples, &operation(kind, codec, &1))
  end

  # Encoders can split identical bytes differently. Flatten only for the untimed check.
  defp comparable(:request, codec, text),
    do: IO.iodata_to_binary(operation(:request, codec, text))

  defp comparable(kind, codec, item), do: operation(kind, codec, item)

  defp operation(:request, codec, text), do: codec.encode_to_iodata!(%{text: text})

  defp operation(kind, codec, line) when kind in [:copy_reply, :copy_dataset],
    do: CodecCopy.decode(codec, line)

  defp operation(:default_dataset, codec, data), do: codec.decode(data)
  defp operation(:reply, codec, line), do: codec.decode(line)
  defp operation(:jsonl, codec, row), do: codec.encode!(row)
  defp operation(:dataset, codec, data), do: codec.decode!(data)

  defp allocated(samples, kind, codec) do
    mfa = {__MODULE__, :operation, 3}
    session = :trace.session_create(:codec_alloc, self(), [])

    try do
      task =
        Task.async(fn ->
          receive do
            :start -> pass(samples, kind, codec)
          end
        end)

      pid = task.pid
      1 = :trace.process(session, pid, true, [:call])
      1 = :trace.function(session, mfa, true, [:call_memory])
      send(pid, :start)
      :ok = Task.await(task, :infinity)
      {:call_memory, [{^pid, n, words}]} = :trace.info(session, mfa, :call_memory)
      true = n == length(samples)
      words * :erlang.system_info(:wordsize) / n
    after
      :trace.session_destroy(session)
    end
  end
end

[output | mode] = System.argv()
CodecReplay.run(output, mode)
