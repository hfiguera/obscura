defmodule MLXWorkload do
  @moduledoc false
  alias Obscura.Eval.Operational.Dataset

  @compile {:no_warn_undefined, [Emily.Memory, EMLX]}
  @datasets [
    generated_large_template_heldout: 48,
    synth_dataset_v2_all: 108,
    nemotron_pii_test_subset_all: 36
  ]

  def prepare(profile, backend, extra) do
    if backend == :emily do
      Application.put_env(:emily, :native_fallback, :raise)
      System.put_env("OBSCURA_EMILY_FALLBACK", "raise")
      System.put_env("OBSCURA_EMILY_DEVICE", "gpu")
    end

    {prep_us, {:ok, runtime}} =
      :timer.tc(fn ->
        Obscura.Profile.prepare(
          profile,
          extra ++
            [
              real_model_backend: backend,
              offline: true,
              compile: [batch_size: 1, sequence_length: 128]
            ]
        )
      end)

    roles =
      Map.new(runtime.resources, fn {role, serving} ->
        %{actual_backend: ^backend, actual_device: :gpu, fallback_occurred: false} =
          serving.backend_metadata

        {:hf, model, options} = serving.model_spec.model
        {role, %{model: model, revision: Keyword.fetch!(options, :revision)}}
      end)

    opts = [profile: runtime, include_text: false, telemetry: false]
    {prep_us, roles, opts}
  end

  def corpus(profile) do
    sets =
      for {ds, count} <- @datasets do
        {:ok, data} = Dataset.load(ds, profile: profile)
        all = Enum.map(data.samples, &{ds, &1})
        sorted = Enum.sort_by(all, fn {_, r} -> byte_size(r.text) end)

        sample =
          for i <- 0..(count - 1),
              do: Enum.at(sorted, div((2 * i + 1) * length(sorted), 2 * count))

        {all, sample, {ds, data.selection_sha256}}
      end

    mix = fn i ->
      Enum.flat_map(sets, &elem(&1, i))
      |> Enum.sort_by(fn {_, r} -> :crypto.hash(:sha256, r.text) end)
    end

    {mix.(0), mix.(1), Map.new(sets, &elem(&1, 2))}
  end

  def hash(term),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic])) |> Base.encode16()

  def reset(:emily), do: Emily.Memory.reset_peak()
  def reset(:emlx), do: EMLX.reset_peak_memory()
  def memory(:emily), do: Emily.Memory.stats()

  def memory(:emlx) do
    m = EMLX.memory_info()
    %{active: m.active_memory, peak: m.peak_memory, cache: m.cache_memory}
  end
end
