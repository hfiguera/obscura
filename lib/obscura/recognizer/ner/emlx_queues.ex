defmodule Obscura.Recognizer.NER.EMLXQueues do
  @moduledoc false

  alias Obscura.Diagnostic

  # Each queue owns a native thread and a Metal stream. Allocate only on
  # explicit request and share one bounded set across both Accurate models.
  def validate(profile, backend, opts) do
    case Keyword.fetch(opts, :emlx_queues) do
      :error ->
        :ok

      {:ok, n} when profile in [:balanced, :accurate] and backend == :emlx and n in 1..4 ->
        :ok

      _other ->
        {:error,
         Diagnostic.new(:profile_requirements_unsatisfied,
           profile: profile,
           component: :profile_options,
           metadata: %{option: :emlx_queues},
           message:
             "emlx_queues requires an integer from 1 to 4 and the EMLX backend on balanced or accurate."
         )}
    end
  end

  def attach(resources, nil), do: {:ok, resources}

  def attach(resources, count) when count in 1..4 do
    queue_module = Module.concat(["EMLX", "CommandQueue"])
    queues = for _ <- 1..count, do: queue_module.new!(:gpu)
    pool = {:atomics.new(1, signed: false), List.to_tuple(queues)}

    {:ok,
     Map.new(resources, fn {role, serving} ->
       metadata = Map.put(serving.backend_metadata, :emlx_queues, count)
       {role, %{serving | emlx_pool: pool, backend_metadata: metadata}}
     end)}
  rescue
    error -> {:error, {:backend_configuration_failed, :emlx, error.__struct__}}
  end

  # Bind in the process executing Nx.Serving.run/2. There is no checkout to
  # leak on timeout or process exit. with_queue restores any outer binding.
  def run({counter, queues}, fun) do
    index = rem(:atomics.add_get(counter, 1, 1) - 1, tuple_size(queues))
    queue = elem(queues, index)
    queue.__struct__.with_queue(queue, fun)
  end
end
