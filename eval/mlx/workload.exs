defmodule MLXWorkload do
  @moduledoc false
  alias Obscura.Eval.Operational.Dataset
  alias Obscura.Recognizer.GLiNER.Native

  @compile {:no_warn_undefined, [Emily.Memory, EMLX]}
  @datasets [
    generated_large_template_heldout: 48,
    synth_dataset_v2_all: 108,
    nemotron_pii_test_subset_all: 36
  ]

  def prepare(:hybrid_gliner_urchade = profile, backend, []) do
    # Only the benchmark injects a native serving into the CPU profile.
    {dir, options} = gliner_options(backend)
    model = verify_gliner!(dir, backend)

    {prep_us, {:ok, runtime}} =
      :timer.tc(fn -> Obscura.Profile.Runtime.build(profile, [model_dir: dir] ++ options) end)

    serving = runtime.resources.gliner

    case backend do
      :ortex ->
        %{execution_providers: [:cpu], runtime_module: Ortex} = serving
        true = serving.paths.onnx_path == Path.join(dir, "model.onnx")

      _ ->
        %{backend: ^backend, device: :gpu, compiler_fallback: :raise, backend_fallback: :raise} =
          serving.metadata

        true = serving.metadata.weights_sha256 == model.weights
    end

    {prep_us, %{gliner: Map.put(model, :config_hash, hash(serving.config))},
     [profile: runtime, include_text: false, telemetry: false]}
  end

  def prepare(profile, backend, extra) do
    if backend == :emily do
      Application.put_env(:emily, :native_fallback, :raise)
      System.put_env("OBSCURA_EMILY_FALLBACK", "raise")
      System.put_env("OBSCURA_EMILY_DEVICE", "gpu")
    end

    {options, models} = model_options(profile)
    options = extra ++ [real_model_backend: backend, offline: true] ++ options
    {prep_us, {:ok, runtime}} = :timer.tc(fn -> Obscura.Profile.prepare(profile, options) end)

    for serving <- Map.values(runtime.resources) do
      %{actual_backend: ^backend, actual_device: :gpu, fallback_occurred: false} =
        serving.backend_metadata
    end

    roles = models.(runtime, backend)
    opts = [profile: runtime, include_text: false, telemetry: false]
    {prep_us, roles, opts}
  end

  defp gliner_options(:ortex) do
    {System.fetch_env!("OBSCURA_GLINER_URCHADE_MODEL_DIR"), [execution_providers: [:cpu]]}
  end

  defp gliner_options(backend) when backend in [:emily, :emlx] do
    builder = fn opts ->
      opts
      |> Obscura.Internal.AdapterOptions.take(:native)
      |> Keyword.put(:backend, backend)
      |> Native.build()
    end

    {System.fetch_env!("OBSCURA_GLINER_NATIVE_MODEL_DIR"), [gliner_serving_builder: builder]}
  end

  defp verify_gliner!(dir, backend) do
    reference =
      File.read!(Path.join(__DIR__, "../gliner/urchade-export-reference.json")) |> JSON.decode!()

    native =
      File.read!(Path.join(__DIR__, "../gliner/urchade-native-emily-evidence.json"))
      |> JSON.decode!()

    files = reference["export"]["files"]
    true = reference["model"]["revision"] == native["model"]["revision"]

    {file, weights} =
      if backend == :ortex,
        do: {"model.onnx", files["model.onnx"]},
        else: {"model.safetensors", native["model"]["weights_sha256"]}

    for name <- ["tokenizer.json", "gliner_config.json"] do
      verify_file!(dir, name, Map.fetch!(files, name))
    end

    verify_file!(dir, file, weights)
    %{model: reference["model"]["id"], revision: reference["model"]["revision"], weights: weights}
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
     fn runtime, backend ->
       backend_module = if backend == :emlx, do: EMLX.Backend, else: Emily.Backend

       %{layout: :native, params: %{embedding: %{data: %^backend_module{}}}} =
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
     fn runtime, _backend ->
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

  def hash(term),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic])) |> Base.encode16()

  # Both runtimes expose clear_cache. Only EMLX exposes a cache limit.
  @gib 1024 * 1024 * 1024
  def cache_threshold(:openmed_pii, _), do: 8 * @gib

  def cache_threshold(:hybrid_gliner_urchade, backend) when backend in [:emily, :emlx] do
    case System.get_env("OBSCURA_GLINER_BENCH_CACHE_GIB", "8") do
      "8" -> 8 * @gib
      "48" -> 48 * @gib
    end
  end

  def cache_threshold(_, _), do: nil

  def trim_cache(nil, _), do: :ok

  def trim_cache(threshold, backend) do
    if memory(backend).cache > threshold do
      case backend do
        :emily -> Emily.Memory.clear_cache()
        :emlx -> EMLX.clear_cache()
      end
    end
  end

  def reset(:ortex), do: :ok
  def reset(:emily), do: Emily.Memory.reset_peak()
  def reset(:emlx), do: EMLX.reset_peak_memory()
  def memory(:ortex), do: nil
  def memory(:emily), do: Emily.Memory.stats()

  def memory(:emlx) do
    m = EMLX.memory_info()
    %{active: m.active_memory, peak: m.peak_memory, cache: m.cache_memory}
  end
end
