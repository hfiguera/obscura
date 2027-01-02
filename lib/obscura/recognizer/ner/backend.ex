defmodule Obscura.Recognizer.NER.Backend do
  @moduledoc """
  Opt-in runtime backend configuration for real local NER serving.

  Obscura's default path stays dependency-light. This module only configures
  accelerator backends when a caller explicitly selects one through options or
  environment variables.
  """

  @supported_backends [:default, :binary, :exla, :emlx]

  @type backend :: :default | :binary | :exla | :emlx

  @doc """
  Applies backend configuration and returns serving options.
  """
  @spec configure(keyword()) :: {:ok, keyword()} | {:error, term()}
  def configure(opts) do
    case selected_backend(opts) do
      {:ok, :default} ->
        {:ok, Keyword.put_new(opts, :backend, :default)}

      {:ok, :binary} ->
        {:ok, opts |> Keyword.put(:backend, :binary) |> Keyword.delete(:defn_options)}

      {:ok, :exla} ->
        configure_exla(opts)

      {:ok, :emlx} ->
        configure_emlx(opts)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Returns telemetry/report-safe backend metadata.
  """
  @spec metadata(keyword()) :: map()
  def metadata(opts) do
    case selected_backend(opts) do
      {:ok, backend} ->
        Map.merge(
          %{
            requested_backend: backend,
            source: backend_source(opts),
            exla_enabled: backend == :exla
          },
          actual_runtime(backend, opts)
        )

      {:error, _reason} ->
        %{
          requested_backend: :unsupported,
          reason: :unsupported_backend,
          source: backend_source(opts)
        }
    end
  end

  @doc """
  Normalizes a user-provided backend name.
  """
  @spec normalize(String.t() | atom() | nil) :: {:ok, backend()} | {:error, term()}
  def normalize(nil), do: {:ok, :default}
  def normalize(""), do: {:ok, :default}
  def normalize(:default), do: {:ok, :default}
  def normalize(:binary), do: {:ok, :binary}
  def normalize(:exla), do: {:ok, :exla}
  def normalize(:emlx), do: {:ok, :emlx}

  def normalize(value) when is_binary(value) do
    case value |> String.downcase() |> String.replace("-", "_") do
      "default" -> {:ok, :default}
      "binary" -> {:ok, :binary}
      "exla" -> {:ok, :exla}
      "emlx" -> {:ok, :emlx}
      _other -> {:error, {:unsupported_real_model_backend, @supported_backends}}
    end
  end

  def normalize(_other),
    do: {:error, {:unsupported_real_model_backend, @supported_backends}}

  defp selected_backend(opts) do
    value =
      Keyword.get(opts, :real_model_backend) || Keyword.get(opts, :backend) ||
        System.get_env("OBSCURA_REAL_MODEL_BACKEND") || legacy_exla_backend()

    normalize(value)
  end

  defp legacy_exla_backend do
    if System.get_env("OBSCURA_EVAL_EXLA") == "1", do: :exla
  end

  defp configure_exla(opts) do
    compiler = Module.concat(["EXLA"])

    with :ok <- ensure_loaded(compiler, :exla, opts),
         {:ok, _started} <- start_application(:exla, opts) do
      {:ok,
       opts
       |> Keyword.put(:backend, :exla)
       |> put_defn_compiler(compiler)}
    else
      {:error, {:missing_optional_dependency, _dep} = reason} -> {:error, reason}
      {:error, reason} -> {:error, {:compiler_start_failed, :exla, reason}}
    end
  end

  defp configure_emlx(opts) do
    # EMLX.Backend defaults to CPU. Pin both tensor placement and compilation.
    options = [compiler: EMLX, device: :gpu]

    with :ok <- ensure_loaded(EMLX, :emlx, opts),
         :ok <- ensure_loaded(EMLX.Backend, :emlx, opts),
         :ok <- ensure_loaded(Nx, :nx, opts),
         :ok <- ensure_loaded(Nx.Defn, :nx, opts),
         {:ok, _started} <- start_application(:emlx, opts),
         :ok <- set_nx_backend({EMLX.Backend, device: :gpu}, opts),
         :ok <- set_nx_defn_options(options, opts) do
      {:ok,
       opts
       |> Keyword.put(:backend, :emlx)
       |> Keyword.update(:defn_options, options, &Keyword.merge(&1, options))}
    else
      {:error, {:missing_optional_dependency, _dep} = reason} -> {:error, reason}
      {:error, reason} -> {:error, {:backend_configuration_failed, :emlx, reason}}
    end
  end

  defp ensure_loaded(module, dependency, opts) do
    checker = Keyword.get(opts, :dependency_checker, &Code.ensure_loaded?/1)

    if checker.(module) do
      :ok
    else
      {:error, {:missing_optional_dependency, dependency}}
    end
  end

  defp start_application(app, opts) do
    opts
    |> Keyword.get(:application_starter, &Application.ensure_all_started/1)
    |> then(& &1.(app))
  end

  defp set_nx_backend(backend, opts) do
    setter = Keyword.get(opts, :nx_backend_setter, &set_default_backend/1)
    setter.(backend)

    :ok
  rescue
    error -> {:error, {:backend_configuration_failed, error.__struct__}}
  end

  defp set_default_backend(backend) do
    # EMLX can start on CPU-only hosts. Check the GPU before changing VM defaults.
    if match?({EMLX.Backend, _}, backend) do
      0 = Nx.to_number(Nx.tensor(0, backend: backend))
    end

    Nx.global_default_backend(backend)
  end

  defp set_nx_defn_options(defn_options, opts) do
    case Keyword.get(opts, :nx_defn_options_setter) do
      # credo:disable-for-next-line Credo.Check.Refactor.Apply
      nil -> apply(Module.concat(["Nx", "Defn"]), :global_default_options, [defn_options])
      setter -> setter.(defn_options)
    end

    :ok
  rescue
    error -> {:error, {:defn_configuration_failed, error.__struct__}}
  end

  defp put_defn_compiler(opts, compiler) do
    defn_options =
      opts
      |> Keyword.get(:defn_options, [])
      |> Keyword.put(:compiler, compiler)

    Keyword.put(opts, :defn_options, defn_options)
  end

  defp backend_source(opts) do
    cond do
      Keyword.has_key?(opts, :real_model_backend) or Keyword.has_key?(opts, :backend) -> :option
      System.get_env("OBSCURA_REAL_MODEL_BACKEND") not in [nil, ""] -> :env
      System.get_env("OBSCURA_EVAL_EXLA") == "1" -> :legacy_exla_env
      true -> :default
    end
  end

  defp actual_runtime(requested_backend, opts) do
    inspector = Keyword.get(opts, :backend_inspector, &default_backend/0)

    case inspector.() do
      {backend_module, backend_opts} ->
        actual_backend = normalize_actual_backend(backend_module)

        %{
          actual_backend: actual_backend,
          actual_device: actual_device(actual_backend, backend_opts),
          backend_proven: actual_backend != :unknown,
          fallback_occurred: fallback_occurred?(requested_backend, actual_backend)
        }

      _other ->
        %{
          actual_backend: :unknown,
          actual_device: :unknown,
          backend_proven: false,
          fallback_occurred: :unknown
        }
    end
  rescue
    _error ->
      %{
        actual_backend: :unknown,
        actual_device: :unknown,
        backend_proven: false,
        fallback_occurred: :unknown
      }
  end

  defp default_backend do
    if Code.ensure_loaded?(Nx), do: Nx.default_backend()
  end

  defp normalize_actual_backend(module) do
    case Atom.to_string(module) do
      "Elixir.EMLX.Backend" -> :emlx
      "Elixir.EXLA.Backend" -> :exla
      "Elixir.Nx.BinaryBackend" -> :binary
      _other -> :unknown
    end
  end

  defp actual_device(:binary, _opts), do: :cpu

  defp actual_device(_backend, opts) when is_list(opts),
    do: Keyword.get(opts, :device, :unknown)

  defp actual_device(_backend, _opts), do: :unknown

  defp fallback_occurred?(:default, _actual), do: false
  defp fallback_occurred?(_requested, :unknown), do: :unknown
  defp fallback_occurred?(requested, actual), do: requested != actual
end
