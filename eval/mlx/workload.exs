defmodule MLXWorkload do
  @moduledoc false
  alias Obscura.Eval.Operational.Dataset

  @compile {:no_warn_undefined, EMLX}
  @datasets [
    generated_large_template_heldout: 48,
    synth_dataset_v2_all: 108,
    nemotron_pii_test_subset_all: 36
  ]

  def prepare(profile, extra \\ []) do
    "emlx" = System.fetch_env!("OBSCURA_REAL_MODEL_BACKEND")
    {options, models} = model_options(profile)
    options = extra ++ [real_model_backend: :emlx, offline: true] ++ options
    {prep_us, {:ok, runtime}} = :timer.tc(fn -> Obscura.Profile.prepare(profile, options) end)

    for serving <- Map.values(runtime.resources) do
      %{actual_backend: :emlx, actual_device: :gpu, fallback_occurred: false} =
        serving.backend_metadata
    end

    roles = models.(runtime)
    opts = [profile: runtime, include_text: false, telemetry: false]
    {prep_us, roles, opts}
  end

  defp model_options(:openmed_pii) do
    checkpoint = System.fetch_env!("OBSCURA_PRIVACY_FILTER_CHECKPOINT")

    files = %{
      "config.json" => "f331f12762118fa98fa35d13821e938e367807f8c919b5727d4bcead04c07c06",
      "model.safetensors" => "e27b99207fcc98834100a773037b4b1105f3569a0ced47c91b1538ed599fb645"
    }

    for {name, expected} <- files do
      verify_file!(checkpoint, name, expected)
    end

    {[checkpoint: checkpoint],
     fn runtime ->
       %{
         layout: :native,
         params: %{embedding: %{data: %{__struct__: EMLX.Backend, ref: {:gpu, _}}}}
       } =
         runtime.resources.privacy_filter

       %{matches_default: true, default_policy_sha256: policy} =
         runtime.backend_metadata.openmed_optimization

       %{
         privacy_filter: %{
           model: "OpenMed/privacy-filter-nemotron-v2",
           files: files,
           policy: policy
         }
       }
     end}
  end

  defp model_options(_) do
    {[compile: [batch_size: 1, sequence_length: 128]],
     fn runtime ->
       Map.new(runtime.resources, fn {role, serving} ->
         {:hf, model, options} = serving.model_spec.model
         {role, %{model: model, revision: Keyword.fetch!(options, :revision)}}
       end)
     end}
  end

  defp verify_file!(dir, name, expected) do
    digest =
      dir
      |> Path.join(name)
      |> File.stream!(1024 * 1024)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()
      |> Base.encode16(case: :lower)

    if digest != expected, do: raise("Unexpected model file: #{name}")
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

  def versions do
    Map.new([:nx, :bumblebee, :axon, :emlx], &{&1, to_string(Application.spec(&1, :vsn))})
  end

  def hash(term),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic])) |> Base.encode16()

  @gib 1024 * 1024 * 1024
  def cache_threshold(:openmed_pii), do: 8 * @gib

  def cache_threshold(_), do: nil

  def trim_cache(nil), do: :ok

  def trim_cache(threshold) do
    if memory().cache > threshold, do: EMLX.clear_cache()
  end

  def memory do
    m = EMLX.memory_info()
    %{active: m.active_memory, peak: m.peak_memory, cache: m.cache_memory}
  end
end
