defmodule Obscura.Recognizer.GLiNER.Ortex do
  @moduledoc """
  Optional Ortex-backed serving for GLiNER span models.
  """

  alias Obscura.Internal.AdapterOptions
  alias Obscura.Recognizer.GLiNER.AdapterSupport
  alias Obscura.Recognizer.GLiNER.Config
  alias Obscura.Recognizer.GLiNER.Decoder
  alias Obscura.Recognizer.GLiNER.Inputs
  alias Obscura.Recognizer.GLiNER.ModelRegistry

  defstruct [
    :model,
    :tokenizer,
    :config,
    :model_spec,
    :paths,
    :runtime_module,
    :provider_metadata,
    execution_providers: [:cpu]
  ]

  @type t :: %__MODULE__{}

  @doc """
  Builds an Ortex GLiNER serving from local model assets.
  """
  @spec build(keyword()) :: {:ok, t()} | {:error, term()}
  def build(opts \\ []) do
    with :ok <- AdapterOptions.validate(opts, :ortex), do: do_build(opts)
  end

  defp do_build(opts) do
    deps = Keyword.get(opts, :dependency_checker, &Code.ensure_loaded?/1)
    runtime = Keyword.get(opts, :ortex_module, Module.concat([Ortex]))

    with {:ok, providers} <- AdapterOptions.ortex_providers(opts),
         :ok <- ensure_dependency(deps, Module.concat([Ortex]), :ortex),
         :ok <- ensure_dependency(deps, Module.concat([Tokenizers, Tokenizer]), :tokenizers),
         {:ok, config} <- Config.new(opts),
         {:ok, spec} <- ModelRegistry.fetch(config.model),
         {:ok, paths} <- ModelRegistry.resolve_paths(spec, opts),
         {:ok, model_config} <- Config.from_model_config_file(paths.config_path, config),
         {:ok, tokenizer} <- load_tokenizer(paths.tokenizer_path),
         {:ok, model} <- load_model(runtime, paths.onnx_path, providers, opts) do
      {:ok,
       %__MODULE__{
         model: model,
         tokenizer: tokenizer,
         config: model_config,
         model_spec: spec,
         paths: paths,
         runtime_module: runtime,
         execution_providers: providers,
         provider_metadata: %{
           requested_execution_providers: providers,
           verification: if(providers == [:cpu], do: :cpu_only, else: :not_profiled)
         }
       }}
    end
  end

  @doc """
  Runs GLiNER inference for one text.
  """
  @spec run(t(), String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  def run(%__MODULE__{} = serving, text, opts \\ []) when is_binary(text) do
    with {:ok, config} <- AdapterSupport.merge_config(serving.config, opts) do
      run_configured(serving, text, config)
    end
  end

  defp run_configured(serving, text, config) do
    with {:ok, prepared} <- Inputs.prepare(serving.tokenizer, text, config),
         {:ok, output} <-
           run_model(serving.runtime_module, serving.model, prepared.tensors),
         {:ok, logits} <- output_logits(output) do
      Decoder.decode(logits, prepared, config, text)
    end
  end

  @doc """
  Runs GLiNER inference for many texts.
  """
  @spec run_many(t(), [String.t()], keyword()) :: {:ok, [[map()]]} | {:error, term()}
  def run_many(%__MODULE__{} = serving, texts, opts \\ []) when is_list(texts) do
    AdapterSupport.run_many(serving.config, texts, opts, &run_configured(serving, &1, &2))
  end

  defp ensure_dependency(checker, module, app) do
    if checker.(module), do: :ok, else: {:error, {:missing_optional_dependency, app}}
  end

  defp load_tokenizer(path) do
    Tokenizers.Tokenizer.from_file(path)
  rescue
    error -> {:error, {:gliner_tokenizer_load_failed, error.__struct__}}
  end

  defp load_model(runtime, path, providers, opts) do
    case Keyword.fetch(opts, :optimization_level) do
      {:ok, level} -> {:ok, runtime.load(path, providers, level)}
      :error -> {:ok, runtime.load(path, providers)}
    end
  rescue
    error -> {:error, {:gliner_onnx_load_failed, error.__struct__, Exception.message(error)}}
  end

  defp run_model(runtime_module, model, tensors) do
    {:ok, runtime_module.run(model, tensors)}
  rescue
    error -> {:error, {:gliner_onnx_run_failed, error.__struct__}}
  end

  defp output_logits({logits}), do: {:ok, logits}
  defp output_logits(logits) when is_struct(logits, Nx.Tensor), do: {:ok, logits}
  defp output_logits(_other), do: {:error, :unsupported_gliner_ortex_output}
end
