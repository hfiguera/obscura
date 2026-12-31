Code.require_file("watch.exs", __DIR__)

defmodule EfficientBatchProbe do
  def run do
    data = IO.read(:stdio, :eof)
    [rows] = Jason.decode!(data) |> Map.values()
    {:ok, rt} = Obscura.Profile.prepare(:efficient, offline: true)
    {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(:efficient)
    14 = length(entities)
    opts = [profile: rt, entities: entities, include_text: false, telemetry: false]
    [action | modes] = System.argv()

    try do
      call = if action == "verify", do: &check/2, else: &redact/2

      jobs =
        for mode <- modes, into: %{} do
          start = System.monotonic_time(:nanosecond)

          {arg, worker} =
            case mode do
              "rows" -> {rows, &batch/3}
              "texts" -> {Enum.map(rows, &hd/1), &texts/3}
              "copy" -> {for([t, g] <- rows, do: [:binary.copy(t), g]), &batch/3}
              "slices" -> {for([t, g] <- rows, do: [detach(t), g]), &batch/3}
              "owned" -> {for([t, _] <- rows, do: :binary.copy(t)), &texts/3}
              "decode" -> {Jason.decode!(data, strings: :copy) |> Map.values() |> hd(), &batch/3}
              "inline" -> {rows, &inline/3}
              "binary_limit" -> {rows, &bin/3}
              "collect" -> {rows, &collect_once/3}
              "heap" -> {rows, &heap/3}
            end

          prep = System.monotonic_time(:nanosecond) - start
          job = BatchWatch.run(action == "trace", fn -> worker.(arg, opts, call) end)
          {mode, Map.put(job, :prep_ns, prep)}
        end

      texts = Enum.map(rows, &hd/1)

      stats = %{
        json_bytes: byte_size(data),
        text_bytes: Enum.sum(Enum.map(texts, &byte_size/1)),
        slices: Enum.count(texts, &(:binary.referenced_byte_size(&1) > byte_size(&1))),
        max_reference: Enum.max(Enum.map(texts, &:binary.referenced_byte_size/1)),
        row_words: :erts_debug.flat_size(rows),
        text_words: :erts_debug.flat_size(texts)
      }

      IO.write(Jason.encode!(%{jobs: jobs, stats: stats, entities: entities}))
    after
      Obscura.Spacy.Serving.stop(rt.resources.spacy)
    end
  end

  defp detach(text) do
    if :binary.referenced_byte_size(text) > byte_size(text), do: :binary.copy(text), else: text
  end

  defp inline(rows, opts, call) do
    Task.async(fn ->
      for [text, _] <- Enum.take(rows, 60), do: call.(:binary.copy(text), opts)
      for [text, _] <- rows, do: call.(:binary.copy(text), opts)
    end)
  end

  defp batch(rows, opts, call) do
    Task.async(fn ->
      for [text, _] <- Enum.take(rows, 60), do: call.(text, opts)
      for [text, _] <- rows, do: call.(text, opts)
    end)
  end

  defp texts(rows, opts, call) do
    Task.async(fn ->
      for text <- Enum.take(rows, 60), do: call.(text, opts)
      for text <- rows, do: call.(text, opts)
    end)
  end

  defp bin(rows, opts, call) do
    Task.async(fn ->
      :erlang.process_flag(:min_bin_vheap_size, 2_097_152)
      for [text, _] <- Enum.take(rows, 60), do: call.(text, opts)
      for [text, _] <- rows, do: call.(text, opts)
    end)
  end

  defp collect_once(rows, opts, call) do
    Task.async(fn ->
      for [text, _] <- Enum.take(rows, 60), do: call.(text, opts)
      :erlang.garbage_collect()
      for [text, _] <- rows, do: call.(text, opts)
    end)
  end

  defp heap(rows, opts, call) do
    Task.async(fn ->
      :erlang.process_flag(:min_heap_size, 32768)
      for [text, _] <- Enum.take(rows, 60), do: call.(text, opts)
      for [text, _] <- rows, do: call.(text, opts)
    end)
  end

  defp check(text, opts) do
    {:ok, %{status: :ran} = r} = Obscura.redact(text, opts)
    {:ok, a} = Obscura.analyze(text, opts)
    :crypto.hash(:sha256, :erlang.term_to_binary({a, r}, [:deterministic])) |> Base.encode16()
  end

  defp redact(text, opts) do
    start = System.monotonic_time()
    {:ok, %{status: :ran}} = Obscura.redact(text, opts)
    System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
  end
end

EfficientBatchProbe.run()
