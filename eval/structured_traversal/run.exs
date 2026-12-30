defmodule StructuredTraversalBenchmark do
  @moduledoc false

  @widths [1_000, 2_000, 4_000, 8_000, 16_000]
  @opts [telemetry: false]
  @samples 5

  def run([output]) do
    {:ok, vault} = Obscura.Vault.Memory.start_link()

    try do
      File.open!(output, [:write], fn file ->
        IO.puts(file, "workload,width,sample,microseconds,reductions")

        for workload <- [:list, :keyword, :map, :restore_list, :restore_keyword, :emails],
            width <- sizes(workload) do
          {call, check} = workload(workload, width, vault)
          measure(call, check)

          for sample <- 1..@samples do
            {us, reductions} = measure(call, check)
            IO.puts(file, Enum.join([workload, width, sample, us, reductions], ","))
          end
        end
      end)
    after
      GenServer.stop(vault)
    end
  end

  defp sizes(:emails), do: [100, 500, 1_000]
  defp sizes(_), do: @widths

  # Each sample starts on a fresh process heap. Construction, spawning and
  # validation stay outside the timed call. Only return aggregate counters.
  defp measure(call, check) do
    Task.async(fn ->
      {:reductions, before} = Process.info(self(), :reductions)
      {us, result} = :timer.tc(call)
      {:reductions, after_call} = Process.info(self(), :reductions)
      true = check.(result)
      {us, after_call - before}
    end)
    |> Task.await(:infinity)
  end

  defp workload(:list, n, _vault) do
    input = Enum.to_list(1..n)

    {fn -> Obscura.redact(input, @opts) end,
     fn {:ok, result} ->
       result.data == input and result.items == []
     end}
  end

  defp workload(:keyword, n, _vault) do
    input = for i <- 1..n, do: {:pin, i}
    opts = [field_policies: %{pin: {:replace, "hidden"}}] ++ @opts

    {fn -> Obscura.redact(input, opts) end,
     fn {:ok, result} ->
       result.data == List.duplicate({:pin, "hidden"}, n) and length(result.items) == n and
         Enum.all?(result.items, &(&1.path == [:pin] and &1.operator == :replace))
     end}
  end

  defp workload(:map, n, _vault) do
    input = Map.new(1..n, &{&1, %{password: &1}})

    {fn -> Obscura.redact(input, @opts) end,
     fn {:ok, result} ->
       # Match the original walker's visit order on each Elixir runtime.
       expected =
         input
         |> Enum.reduce_while([], fn {key, _}, paths -> {:cont, [[key, :password] | paths]} end)
         |> Enum.reverse()

       result.data == Map.new(1..n, &{&1, %{password: "[REDACTED]"}}) and
         Enum.map(result.items, & &1.path) == expected
     end}
  end

  defp workload(:emails, n, _vault) do
    input = List.duplicate("a@example.org and b@example.org", n)

    {fn -> Obscura.redact(input, @opts) end,
     fn {:ok, result} ->
       expected = for i <- 0..(n - 1), offset <- [0, 18], do: {[i], offset}

       result.data == List.duplicate("[EMAIL] and [EMAIL]", n) and
         Enum.map(result.items, &{&1.path, &1.source_byte_start}) == expected
     end}
  end

  defp workload(mode, n, vault) when mode in [:restore_list, :restore_keyword] do
    input = if mode == :restore_list, do: Enum.to_list(1..n), else: Enum.map(1..n, &{:id, &1})
    opts = [vault: vault] ++ @opts
    {fn -> Obscura.rehydrate(input, opts) end, &(&1 == {:ok, input})}
  end
end

StructuredTraversalBenchmark.run(System.argv())
