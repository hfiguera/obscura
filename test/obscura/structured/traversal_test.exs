defmodule Obscura.Structured.TraversalTest do
  use ExUnit.Case, async: true

  alias Obscura.Structured
  alias Obscura.Vault.Memory

  test "a deep path stays root-first up to the configured limit" do
    keys = Enum.to_list(1..100)
    data = Enum.reduce(Enum.reverse(keys), %{secret: 1}, fn key, child -> %{key => child} end)

    assert {:ok, [%{path: path}]} = Structured.analyze(data, max_depth: 100)
    assert path == keys ++ [:secret]
    assert {:error, :max_depth_exceeded} = Structured.analyze(data, max_depth: 99)
  end

  test "preserves duplicate keys, drops and the order of multiple items per child" do
    rows = [
      [note: "a@example.org and b@example.org", code: 123, note: "c@example.org"],
      [code: 456, note: "d@example.org", code: 789]
    ]

    opts = [field_policies: %{code: :drop}, entities: [:email]]
    assert {:ok, result} = Obscura.redact(%{rows: rows}, opts)

    assert result.data == %{
             rows: [[note: "[EMAIL] and [EMAIL]", note: "[EMAIL]"], [note: "[EMAIL]"]]
           }

    assert Enum.map(result.items, &{&1.path, &1.operator, &1.source_byte_start}) == [
             {[:rows, 0, :note], :replace, 0},
             {[:rows, 0, :note], :replace, 18},
             {[:rows, 0, :code], :drop, 0},
             {[:rows, 0, :note], :replace, 0},
             {[:rows, 1, :code], :drop, 0},
             {[:rows, 1, :note], :replace, 0},
             {[:rows, 1, :code], :drop, 0}
           ]

    assert {:ok, items} = Structured.analyze(%{rows: rows}, opts)
    assert items == result.items
  end

  test "map items follow the original reduce_while visit order when every field is dropped" do
    input = Map.new(1..100, &{&1, &1})
    fields = Map.new(input, fn {k, _} -> {k, :drop} end)

    # On older Elixir releases Enum.map/2 can visit a map in the opposite
    # order. Use the traversal on main as the reference for this runtime.
    expected =
      input
      |> Enum.reduce_while([], fn {key, _}, paths -> {:cont, [[key] | paths]} end)
      |> Enum.reverse()

    assert {:ok, %{data: data, items: items}} = Obscura.redact(input, field_policies: fields)
    assert data == %{}
    assert Enum.map(items, & &1.path) == expected
  end

  test "vault allocation and restoration follow input order through repeated keys" do
    vault = start_supervised!(Memory)
    rows = [[pin: "one", pin: "two"], [], [pin: "three", pin: "one"]]
    opts = [vault: vault, field_policies: %{pin: {:operator, %{type: :pseudonymize}}}]
    assert {:ok, result} = Obscura.redact(rows, opts)

    assert result.data == [
             [pin: "<<FIELD_001>>", pin: "<<FIELD_002>>"],
             [],
             [pin: "<<FIELD_003>>", pin: "<<FIELD_001>>"]
           ]

    assert {:ok, ^rows} = Obscura.rehydrate(result.data, vault: vault)
  end

  test "redaction and restoration halt on the first error" do
    vault = start_supervised!(Memory)
    assert {:error, :invalid_utf8} = Obscura.redact([0, <<255>>, [1 | :bad_tail]])

    assert {:error, :invalid_utf8} =
             Obscura.redact(row: 1, row: <<255>>, row: [1 | :bad_tail])

    for input <- [[0, "<<EMAIL_999>>", <<255>>], [row: 0, row: "<<EMAIL_999>>", row: <<255>>]] do
      assert {:error, {:token_not_found, _}} =
               Obscura.rehydrate(input, vault: vault, unknown: :error)
    end
  end

  # A process-local work budget avoids wall-clock assertions on shared CI.
  # Eight times as many siblings should cost substantially less than 64x.
  for kind <- [:list, :keyword, :map, :restore_list, :restore_keyword] do
    test "bounded work per sibling for #{kind}" do
      kind = unquote(kind)
      reductions(kind, 16)
      small = reductions(kind, 1_000)
      large = reductions(kind, 8_000)
      assert large < 16 * small
    end
  end

  defp reductions(kind, n) do
    Task.async(fn ->
      {input, action} = workload(kind, n)
      {:reductions, before} = Process.info(self(), :reductions)
      {:ok, _} = action.(input)
      {:reductions, after_call} = Process.info(self(), :reductions)
      after_call - before
    end)
    |> Task.await()
  end

  defp workload(:list, n), do: {Enum.to_list(1..n), &Obscura.redact/1}
  defp workload(:keyword, n), do: {List.duplicate({:pin, 7}, n), &Obscura.redact/1}
  defp workload(:map, n), do: {Map.new(1..n, &{&1, %{password: &1}}), &Obscura.redact/1}
  defp workload(:restore_list, n), do: {Enum.to_list(1..n), &Obscura.rehydrate/1}
  defp workload(:restore_keyword, n), do: {List.duplicate({:id, 7}, n), &Obscura.rehydrate/1}
end
