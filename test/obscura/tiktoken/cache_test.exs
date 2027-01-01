defmodule Obscura.Tiktoken.CacheTest do
  use ExUnit.Case, async: true

  alias Obscura.Tiktoken.Cache

  test "concurrent readers share one build while other encodings can load independently" do
    key = unique_key()
    other = unique_key()
    owner = self()

    builder =
      Task.async(fn ->
        Cache.fetch(key, fn ->
          send(owner, :building)

          receive do
            :finish -> {:ok, :first}
          end
        end)
      end)

    assert_receive :building, 5_000

    readers =
      for _ <- 1..12 do
        Task.async(fn ->
          send(owner, :reading)
          Cache.fetch(key, fn -> {:ok, :duplicate} end)
        end)
      end

    for _ <- readers, do: assert_receive(:reading, 5_000)
    assert {:ok, :second} = Cache.fetch(other, fn -> {:ok, :second} end)
    send(builder.pid, :finish)
    assert Task.await(builder) == {:ok, :first}
    assert Task.await_many(readers) == List.duplicate({:ok, :first}, length(readers))
    assert {:ok, :first} = Cache.fetch(key, fn -> flunk("rebuilt a warm encoding") end)
  end

  test "a failed load is retried and only the successful result is published" do
    key = unique_key()
    assert {:error, :missing} = Cache.fetch(key, fn -> {:error, :missing} end)
    assert {:ok, :loaded} = Cache.fetch(key, fn -> {:ok, :loaded} end)
    assert {:ok, :loaded} = Cache.fetch(key, fn -> flunk("lost the retried result") end)
  end

  test "a killed builder releases its lock so a waiting reader can recover" do
    key = unique_key()
    owner = self()

    {pid, monitor} =
      spawn_monitor(fn ->
        Cache.fetch(key, fn ->
          send(owner, :building)
          Process.sleep(:infinity)
        end)
      end)

    on_exit(fn -> Process.exit(pid, :kill) end)
    assert_receive :building, 5_000

    reader =
      Task.async(fn ->
        send(owner, :reading)
        Cache.fetch(key, fn -> {:ok, :recovered} end)
      end)

    assert_receive :reading, 5_000
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}, 5_000
    assert Task.await(reader) == {:ok, :recovered}
  end

  defp unique_key do
    key = {__MODULE__, make_ref()}
    on_exit(fn -> :persistent_term.erase(key) end)
    key
  end
end
