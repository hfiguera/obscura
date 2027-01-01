defmodule Obscura.Tiktoken.Cache do
  @moduledoc false

  # Cache only the registry's fixed set of encodings. A lock is local to one
  # encoding on this BEAM, just like the persistent term it protects.
  @retry_ms 20

  @spec fetch(term(), (-> {:ok, value} | {:error, term()})) :: {:ok, value} | {:error, term()}
        when value: term()
  def fetch(key, build) do
    case :persistent_term.get(key, :missing) do
      :missing -> load_once(key, build)
      encoding -> {:ok, encoding}
    end
  end

  defp load_once(key, build) do
    # Recheck the cache between attempts instead of queuing all cold readers
    # behind the lock after the first reader has already published the result.
    case :global.trans({key, self()}, fn -> publish(key, build) end, [node()], 0) do
      :aborted ->
        Process.sleep(@retry_ms)
        fetch(key, build)

      result ->
        result
    end
  end

  defp publish(key, build) do
    # Another reader may have finished between our cache miss and lock acquisition.
    case :persistent_term.get(key, :missing) do
      :missing ->
        with {:ok, encoding} <- build.() do
          :persistent_term.put(key, encoding)
          # Return the shared value even to the builder, freeing its private copy.
          {:ok, :persistent_term.get(key)}
        end

      encoding ->
        {:ok, encoding}
    end
  end
end
