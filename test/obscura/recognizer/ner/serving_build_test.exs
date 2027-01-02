defmodule Obscura.Recognizer.NER.ServingBuildTest do
  use ExUnit.Case, async: true

  alias Obscura.Recognizer.NER.Serving

  defmodule FakeBumblebee do
    def load_model({:hf, "dslim/bert-base-NER"}, []), do: {:ok, :model_info}
    def load_tokenizer({:hf, "google-bert/bert-base-cased"}, []), do: {:ok, :tokenizer}
  end

  defmodule FakeBumblebeeText do
    def token_classification(:model_info, :tokenizer, opts) do
      {:fake_serving, opts}
    end
  end

  defmodule InlineText do
    def token_classification(:model_info, :tokenizer, opts) do
      owner = self()
      key = {:sequence_length, opts[:compile][:sequence_length]}

      Nx.Serving.new(
        fn batch_key, options ->
          send(owner, {:compiled, batch_key, options})
          Nx.Defn.jit(&Function.identity/1, compiler: Nx.Defn.Evaluator)
        end,
        opts[:defn_options]
      )
      |> Nx.Serving.process_options(batch_keys: [key])
      |> Nx.Serving.client_preprocessing(fn value ->
        batch = [Nx.tensor(value)] |> Nx.Batch.stack() |> Nx.Batch.key(key)
        {batch, :input}
      end)
    end
  end

  defmodule OfflineMissBumblebee do
    def load_model(_repository, _opts) do
      {:error, "could not find file in local cache and outgoing traffic is disabled"}
    end
  end

  defmodule InterruptedBumblebee do
    def load_model(_repository, _opts) do
      {:error, "failed to make an HTTP request, reason: download failed"}
    end
  end

  defmodule RetryBumblebee do
    def load_model(_repository, _opts), do: {:ok, :model_info}

    def load_tokenizer(_repository, _opts) do
      attempts = Process.get({__MODULE__, :attempts}, 0) + 1
      Process.put({__MODULE__, :attempts}, attempts)

      if attempts == 1,
        do: {:error, "temporary repository failure"},
        else: {:ok, :tokenizer}
    end
  end

  test "missing Nx.Serving returns safe optional dependency error" do
    assert {:error, {:missing_optional_dependency, :nx}} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :default,
               dependency_checker: fn _module -> false end,
               telemetry: false
             )
  end

  test "missing Bumblebee returns safe optional dependency error" do
    assert {:error, {:missing_optional_dependency, :bumblebee}} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :default,
               dependency_checker: fn
                 Nx.Serving -> true
                 _module -> false
               end,
               telemetry: false
             )
  end

  test "unknown model alias returns safe error" do
    assert {:error, {:unsupported_model, :unknown_model}} =
             Serving.build(model: :unknown_model, telemetry: false)
  end

  test "builds a wrapped serving with fake optional modules" do
    assert {:ok, serving} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :default,
               dependency_checker: fn _module -> true end,
               bumblebee_module: FakeBumblebee,
               bumblebee_text_module: FakeBumblebeeText,
               compile: [batch_size: 1, sequence_length: 128],
               telemetry: false
             )

    assert %Serving{} = serving
    assert serving.backend == :default
    assert serving.model_spec.id == :dslim_bert_base_ner
    assert {:fake_serving, opts} = serving.serving
    assert opts[:aggregation] == :same
    assert opts[:compile] == [batch_size: 1, sequence_length: 128]
  end

  test "configures explicit Emily backend without mandatory dependency side effects" do
    assert {:ok, serving} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :emily,
               emily_device: :gpu,
               emily_fallback: :raise,
               dependency_checker: fn _module -> true end,
               application_env_putter: fn :emily, :fallback, :raise -> :ok end,
               application_starter: fn :emily -> {:ok, [:emily]} end,
               nx_backend_setter: fn {Emily.Backend, device: :gpu} -> :ok end,
               nx_defn_options_setter: fn compiler: Emily.Compiler -> :ok end,
               bumblebee_module: FakeBumblebee,
               bumblebee_text_module: FakeBumblebeeText,
               telemetry: false
             )

    assert serving.backend == :emily
    assert {:fake_serving, opts} = serving.serving
    assert opts[:defn_options] == [compiler: Emily.Compiler]
  end

  test "experimental EMLX pins both Nx and the shared compiled function to GPU" do
    assert {:ok, model} =
             Serving.build(
               backend: "EMLX",
               dependency_checker: fn _module -> true end,
               application_starter: fn :emlx -> {:ok, [:emlx]} end,
               nx_backend_setter: fn {EMLX.Backend, device: :gpu} -> :ok end,
               nx_defn_options_setter: fn [compiler: EMLX, device: :gpu] -> :ok end,
               backend_inspector: fn -> {EMLX.Backend, device: :gpu} end,
               bumblebee_module: FakeBumblebee,
               bumblebee_text_module: InlineText,
               telemetry: false
             )

    assert model.backend == :emlx

    assert %{
             requested_backend: :emlx,
             actual_backend: :emlx,
             actual_device: :gpu,
             fallback_occurred: false,
             emily_device: nil,
             emily_fallback: nil
           } = model.backend_metadata

    assert_received {:compiled, {:sequence_length, 128}, [compiler: EMLX, device: :gpu]}
    tasks = for i <- 1..4, do: Task.async(fn -> Nx.Serving.run(model.serving, i) end)
    assert Enum.map(Task.await_many(tasks), &Nx.to_flat_list/1) == [[1], [2], [3], [4]]
    refute_received {:compiled, _, _}
  end

  test "requesting EMLX without the optional dependency fails before loading models" do
    assert {:error, {:missing_optional_dependency, :emlx}} =
             Serving.build(real_model_backend: :emlx, dependency_checker: &(&1 != EMLX))
  end

  test "fixed-shape Emily compilation belongs to the serving and is shared across callers" do
    serving = inline_serving(Emily.Compiler)
    assert_received {:compiled, {:sequence_length, 128}, [compiler: Emily.Compiler]}

    tasks = for i <- 1..4, do: Task.async(fn -> Nx.Serving.run(serving, i) end)
    assert Enum.map(Task.await_many(tasks), &Nx.to_flat_list/1) == [[1], [2], [3], [4]]
    refute_received {:compiled, _, _}

    inline_serving(Emily.Compiler)
    assert_received {:compiled, {:sequence_length, 128}, [compiler: Emily.Compiler]}
  end

  test "changing compiler options bypasses the prepared Emily function" do
    serving = inline_serving(Emily.Compiler)
    assert_received {:compiled, _, _}
    changed = Nx.Serving.defn_options(serving, compiler: Nx.Defn.Evaluator)
    assert Nx.to_flat_list(Nx.Serving.run(changed, 7)) == [7]
    assert_received {:compiled, {:sequence_length, 128}, [compiler: Nx.Defn.Evaluator]}
  end

  test "an unexpected sequence length uses the original initializer" do
    serving = inline_serving(Emily.Compiler)
    assert_received {:compiled, {:sequence_length, 128}, _}

    changed =
      Nx.Serving.client_preprocessing(serving, fn value ->
        batch = [Nx.tensor(value)] |> Nx.Batch.stack() |> Nx.Batch.key({:sequence_length, 32})
        {batch, :input}
      end)

    assert Nx.to_flat_list(Nx.Serving.run(changed, 9)) == [9]
    assert_received {:compiled, {:sequence_length, 32}, [compiler: Emily.Compiler]}
  end

  test "other compilers keep their normal inline initialization" do
    serving = inline_serving(Nx.Defn.Evaluator)
    refute_received {:compiled, _, _}
    assert Nx.to_flat_list(Nx.Serving.run(serving, 5)) == [5]
    assert_received {:compiled, {:sequence_length, 128}, [compiler: Nx.Defn.Evaluator]}
  end

  defp inline_serving(compiler) do
    {:ok, model} =
      Serving.build(
        real_model_backend: :default,
        dependency_checker: fn _ -> true end,
        bumblebee_module: FakeBumblebee,
        bumblebee_text_module: InlineText,
        defn_options: [compiler: compiler],
        telemetry: false
      )

    model.serving
  end

  test "explicit Emily backend fails safely when Emily is unavailable" do
    assert {:error, {:missing_optional_dependency, :emily}} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :emily,
               dependency_checker: fn
                 Emily -> false
                 _module -> true
               end,
               telemetry: false
             )
  end

  test "backend metadata distinguishes requested and proven runtime backend" do
    metadata =
      Obscura.Recognizer.NER.Backend.metadata(
        real_model_backend: :emily,
        emily_fallback: :raise,
        backend_inspector: fn -> {Emily.Backend, device: :gpu} end
      )

    assert metadata.requested_backend == :emily
    assert metadata.actual_backend == :emily
    assert metadata.actual_device == :gpu
    assert metadata.backend_proven == true
    assert metadata.fallback_occurred == false
  end

  test "classifies offline cache misses without retaining dependency text" do
    assert {:error, {:missing_model_asset, :model_cache}} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :default,
               dependency_checker: fn _module -> true end,
               bumblebee_module: OfflineMissBumblebee,
               telemetry: false
             )
  end

  test "classifies interrupted downloads without retaining dependency text" do
    assert {:error, {:model_download_interrupted, :model}} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :default,
               asset_load_retry_delay: 0,
               dependency_checker: fn _module -> true end,
               bumblebee_module: InterruptedBumblebee,
               telemetry: false
             )
  end

  test "retries one transient online tokenizer load and reports the retry stage" do
    Process.delete({RetryBumblebee, :attempts})
    parent = self()

    assert {:ok, %Serving{}} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :default,
               asset_load_retry_delay: 0,
               dependency_checker: fn _module -> true end,
               bumblebee_module: RetryBumblebee,
               bumblebee_text_module: FakeBumblebeeText,
               stage_observer: fn event -> send(parent, {:stage, event}) end,
               telemetry: false
             )

    assert Process.get({RetryBumblebee, :attempts}) == 2
    assert_received {:stage, %{stage: :tokenizer_load_retry, status: :started}}
    assert_received {:stage, %{stage: :tokenizer_load_retry, status: :ok}}
  end

  test "offline mode never retries dependency failures" do
    Process.delete({RetryBumblebee, :attempts})

    assert {:error, {:tokenizer_load_failed, :dependency_error}} =
             Serving.build(
               model: :dslim_bert_base_ner,
               real_model_backend: :default,
               offline: true,
               dependency_checker: fn _module -> true end,
               bumblebee_module: RetryBumblebee,
               bumblebee_text_module: FakeBumblebeeText,
               telemetry: false
             )

    assert Process.get({RetryBumblebee, :attempts}) == 1
  end
end
