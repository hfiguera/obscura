defmodule Obscura.Eval.ModelSuites do
  @moduledoc false

  alias Obscura.PrivacyFilter.Checkpoint.Layout
  alias Obscura.Recognizer.GLiNER.ModelRegistry
  alias Obscura.Spacy.Assets

  @integration %{"efficient" => :spacy_model, "ner" => :real_model}
  @experimental ~w(privacy_filter privacy_filter_parity gliner_ortex gliner_knowledgator
                   gliner_urchade gliner_coreml gliner_nvidia gliner_native gliner_spikes)a
  @tags Map.values(@integration) ++ @experimental
  @onnx %{
    gliner_knowledgator: {:knowledgator_gliner_pii_base_v1, "OBSCURA_GLINER_MODEL_DIR"},
    gliner_urchade: {:urchade_gliner_multi_pii_v1, "OBSCURA_GLINER_URCHADE_MODEL_DIR"},
    gliner_nvidia: {:nvidia_gliner_pii_v1, "OBSCURA_GLINER_NVIDIA_MODEL_DIR"}
  }

  def check_selected!(includes, env) do
    if :experimental in includes, do: experimental_usage!()

    for tag <- includes, tag in @tags, do: check!(tag, env)
    :ok
  end

  # Keep the documented spaCy opt-in for existing file-specific commands.
  # Dependency switches alone must never opt a checkout into model inference.
  def exclusions(env) do
    base = [experimental: true, real_model: true]
    if blank?(env["OBSCURA_SPACY_MODEL_DIR"]), do: [spacy_model: true] ++ base, else: base
  end

  def select!(:integration, []), do: Map.values(@integration)

  def select!(:integration, ["--profile", profile]) when is_map_key(@integration, profile),
    do: [Map.fetch!(@integration, profile)]

  def select!(:integration, _args),
    do: Mix.raise("Usage: mix test.integration [--profile efficient|ner]")

  def select!(:experimental, ["--suite", suite]) do
    case Enum.find(@experimental, &(Atom.to_string(&1) == suite)) do
      nil -> experimental_usage!()
      tag -> [tag]
    end
  end

  def select!(:experimental, _args), do: experimental_usage!()

  @spec experimental_usage!() :: no_return()
  defp experimental_usage!,
    do: Mix.raise("Usage: mix test.experimental --suite " <> Enum.join(@experimental, "|"))

  def run(group, args) do
    tags = select!(group, args)
    Mix.Task.run("test", Enum.flat_map(tags, &["--only", Atom.to_string(&1)]))
  end

  def check!(:spacy_model, env) do
    case Assets.validate(
           model_dir: env["OBSCURA_SPACY_MODEL_DIR"],
           native_binary: env["OBSCURA_SPACY_BINARY"]
         ) do
      {:ok, _paths} ->
        :ok

      {:error, diagnostic} ->
        Mix.raise(
          "Efficient needs verified local assets (#{diagnostic.code}). Check OBSCURA_SPACY_BINARY and OBSCURA_SPACY_MODEL_DIR."
        )
    end
  end

  def check!(:real_model, env) do
    case ner_backend!(env) do
      :emily -> emily!()
      :emlx -> require_modules!([EMLX, EMLX.Backend], "OBSCURA_REAL_MODEL_BACKEND=emlx")
      :exla -> exla!()
    end
  end

  def check!(tag, env) when tag in [:privacy_filter, :privacy_filter_parity] do
    layout = if tag == :privacy_filter, do: :native, else: :python_original
    path = checkpoint!(tag, env)

    unless Layout.validate(path, layout) == :ok do
      Mix.raise("OBSCURA_PRIVACY_FILTER_CHECKPOINT must contain a #{layout} checkpoint.")
    end

    case privacy_backend!(tag, env) do
      :emlx -> require_modules!([EMLX, EMLX.Backend], "OBSCURA_PRIVACY_FILTER_BACKEND=emlx")
      :emily -> emily!()
      :exla -> exla!()
      :binary -> :ok
    end
  end

  def check!(:gliner_ortex, _env) do
    require_modules!([Ortex.Backend], "OBSCURA_GLINER_ORTEX=1")
  end

  def check!(tag, env) when is_map_key(@onnx, tag) do
    {model, key} = Map.fetch!(@onnx, tag)
    dir = directory!(env, key)
    {:ok, spec} = ModelRegistry.fetch(model)
    check_paths!(ModelRegistry.resolve_paths(spec, model_dir: dir), key)
    require_modules!([Ortex, Tokenizers.Tokenizer], "OBSCURA_GLINER_ORTEX=1")
  end

  def check!(:gliner_coreml, env) do
    unless :os.type() == {:unix, :darwin}, do: Mix.raise("CoreML requires macOS.")
    check!(:gliner_urchade, env)
  end

  def check!(:gliner_native, env) do
    key = "OBSCURA_GLINER_NATIVE_MODEL_DIR"
    dir = directory!(env, key)
    {:ok, spec} = ModelRegistry.fetch(:urchade_gliner_multi_pii_v1)
    check_paths!(ModelRegistry.resolve_native_paths(spec, model_dir: dir), key)

    oracle!(
      env,
      "OBSCURA_GLINER_NATIVE_ORACLE_DIR",
      ".cache/gliner-native-full-parity",
      "full_oracle.safetensors"
    )

    case Map.get(env, "OBSCURA_GLINER_NATIVE_BACKEND", "emily") do
      "emily" ->
        require_modules!(
          [Emily.Compiler, Emily.Backend, Tokenizers.Tokenizer],
          "OBSCURA_GLINER_NATIVE=1"
        )

      "emlx" ->
        require_modules!(
          [EMLX, EMLX.Backend, Tokenizers.Tokenizer],
          "OBSCURA_GLINER_NATIVE_BACKEND=emlx"
        )

      _ ->
        Mix.raise("Choose emily or emlx for OBSCURA_GLINER_NATIVE_BACKEND.")
    end
  end

  def check!(:gliner_spikes, env) do
    oracle!(
      env,
      "OBSCURA_GLINER_NATIVE_SPIKE_DIR",
      ".cache/gliner-native-spikes",
      "oracles.safetensors"
    )

    emily!()
  end

  # The Nx evaluator cannot complete this end-to-end test within its timeout.
  def ner_backend!(env) do
    case Map.get(env, "OBSCURA_REAL_MODEL_BACKEND", "exla") do
      "emily" ->
        :emily

      "emlx" ->
        :emlx

      "exla" ->
        :exla

      _ ->
        Mix.raise("Choose emily, emlx or exla for OBSCURA_REAL_MODEL_BACKEND in the NER suite.")
    end
  end

  def checkpoint!(:privacy_filter_parity, env) do
    directory!(
      Map.put_new(
        env,
        "OBSCURA_PRIVACY_FILTER_CHECKPOINT",
        ".cache/privacy-filter/openai-original"
      ),
      "OBSCURA_PRIVACY_FILTER_CHECKPOINT"
    )
  end

  def checkpoint!(:privacy_filter, env), do: directory!(env, "OBSCURA_PRIVACY_FILTER_CHECKPOINT")

  def privacy_backend!(tag, env) do
    default = if tag == :privacy_filter, do: "exla", else: "emily"

    case Map.get(env, "OBSCURA_PRIVACY_FILTER_BACKEND", default) do
      "binary" -> :binary
      "emily" -> :emily
      "emlx" when tag == :privacy_filter -> :emlx
      "exla" when tag == :privacy_filter -> :exla
      _ -> Mix.raise("Unsupported OBSCURA_PRIVACY_FILTER_BACKEND for #{tag}.")
    end
  end

  defp directory!(env, key) do
    path = env[key]
    if blank?(path) or not File.dir?(path), do: Mix.raise("Set #{key} to a local directory.")
    path
  end

  defp blank?(value), do: is_nil(value) or String.trim(value) == ""

  defp oracle!(env, key, default, file) do
    unless File.regular?(Path.join(Map.get(env, key, default), file)),
      do: Mix.raise("Set #{key} to the directory containing #{file}.")
  end

  defp check_paths!({:ok, _paths}, _key), do: :ok
  defp check_paths!({:error, {reason, _path}}, key), do: Mix.raise("Check #{key} (#{reason}).")

  defp emily!,
    do: require_modules!([Emily.Compiler, Emily.Backend], "OBSCURA_REAL_MODEL_BACKEND=emily")

  defp exla!, do: require_modules!([EXLA, EXLA.Backend], "OBSCURA_REAL_MODEL=1")

  defp require_modules!(modules, flag) do
    unless Enum.all?(modules, &Code.ensure_loaded?/1),
      do:
        Mix.raise(
          "Missing optional dependencies. Run #{flag} mix deps.get and keep #{flag} set for the test."
        )
  end
end
