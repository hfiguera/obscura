defmodule Obscura.Recognizer.GLiNER.OrtexTest do
  use ExUnit.Case, async: true

  alias Obscura.ConfigurationError
  alias Obscura.Recognizer.GLiNER
  alias Obscura.Recognizer.GLiNER.Ortex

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
    for option <- ~w(backend weights_path shape_buckets verify_weights_hash backend_transfer
                     defn_jit manifest_path application_starter)a do
      assert {:error, %ConfigurationError{option: ^option}} =
               GLiNER.analyze("text", [{option, true}])
    end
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
