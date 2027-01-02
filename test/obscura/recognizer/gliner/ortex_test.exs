defmodule Obscura.Recognizer.GLiNER.OrtexTest do
  use ExUnit.Case, async: true

  alias Obscura.ConfigurationError
  alias Obscura.Recognizer.GLiNER
  alias Obscura.Recognizer.GLiNER.Ortex

  defmodule EdgeRuntime do
    def load(path, [:cpu]), do: path

    def run(_model, {_ids, _attention, _words, _length}) do
      Nx.tensor([[[[2.0, 2.0, 2.0]]]])
    end
  end

  test "the recognizer uses Ortex by default and accepts the explicit adapter" do
    opts = [dependency_checker: fn _ -> false end]
    assert {:error, {:missing_optional_dependency, :ortex}} = GLiNER.analyze("text", opts)

    assert {:error, {:missing_optional_dependency, :ortex}} =
             GLiNER.analyze_many(["text"], [adapter: :ortex] ++ opts)
  end

  test "the retired adapter cannot silently use Ortex or a supplied serving" do
    assert {:error, {:unsupported_gliner_adapter, :native}} =
             GLiNER.analyze("text", adapter: :native)

    assert {:error, {:unsupported_gliner_adapter, :native}} =
             GLiNER.analyze_many(["text"], adapter: :native, serving: %Ortex{})

    assert {:error, {:unsupported_gliner_serving, :invalid}} =
             GLiNER.analyze("text", serving: :invalid)
  end

  test "rejects retired build options before loading a model" do
    retired = ~w(backend weights_path shape_buckets verify_weights_hash backend_transfer
                 defn_jit manifest_path application_starter class_token_index embed_ent_token)a

    for option <- retired do
      assert {:error, %ConfigurationError{option: ^option}} =
               GLiNER.analyze("text", [{option, true}])
    end
  end

  @tag :tmp_dir
  test "selects the requested Edge artifact and keeps token-level inputs across overrides",
       %{tmp_dir: dir} do
    on_exit(fn -> File.rm_rf!(dir) end)
    model = Path.join(dir, "onnx/model_quint8.onnx")
    File.mkdir_p!(Path.dirname(model))
    File.touch!(model)

    File.write!(
      Path.join(dir, "gliner_config.json"),
      JSON.encode!(%{
        model_type: "gliner",
        span_mode: "token_level",
        words_splitter_type: "whitespace"
      })
    )

    File.write!(
      Path.join(dir, "tokenizer.json"),
      JSON.encode!(%{model: %{type: "WordLevel", vocab: %{"[UNK]" => 0}, unk_token: "[UNK]"}})
    )

    opts = [
      model_dir: dir,
      model: :knowledgator_gliner_pii_edge_v1,
      label_profile: :edge_open_class,
      onnx_variant: :quantized,
      dependency_checker: fn _ -> true end,
      ortex_module: EdgeRuntime
    ]

    assert {:ok, serving} = Ortex.build(opts)
    assert serving.model == model

    assert {:ok, [%{text: "Rachel", entity: :person}]} =
             Ortex.run(serving, "Rachel", threshold: 0.4)

    assert {:ok, [[], []]} = Ortex.run_many(serving, ["Rachel", "Sam"], threshold: 0.95)
  end

  test "rejects retired profiling options and CoreML before loading any assets" do
    for key <- [:coreml_options, :profile_prefix] do
      assert {:error, %ConfigurationError{code: :unknown_option, option: ^key}} =
               Ortex.build([{key, nil}])
    end

    for providers <- [[:coreml], [:cpu, :coreml], [:unknown], []] do
      assert {:error, %ConfigurationError{code: :invalid_option, option: :execution_providers}} =
               Ortex.build(execution_providers: providers)
    end
  end

  test "returns clear missing Ortex dependency error" do
    assert {:error, {:missing_optional_dependency, :ortex}} =
             Ortex.build(dependency_checker: fn _module -> false end)
  end

  test "returns clear missing Tokenizers dependency error" do
    assert {:error, {:missing_optional_dependency, :tokenizers}} =
             Ortex.build(dependency_checker: fn module -> module == :"Elixir.Ortex" end)
  end
end
