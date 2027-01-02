defmodule Obscura.Eval.ModelSuitesTest do
  use ExUnit.Case, async: true

  alias Obscura.Eval.ModelSuites

  test "dependency flags and blank asset paths cannot opt ordinary tests into inference" do
    env = %{
      "OBSCURA_REAL_MODEL" => "1",
      "OBSCURA_GLINER_ORTEX" => "1",
      "OBSCURA_GLINER_URCHADE_MODEL_DIR" => "/local/model",
      "OBSCURA_SPACY_MODEL_DIR" => "  "
    }

    filters = ModelSuites.exclusions(env)

    for tags <- [
          %{spacy_model: true},
          %{real_model: true},
          %{experimental: true, gliner_urchade: true}
        ] do
      assert {:excluded, _} = ExUnit.Filters.eval([], filters, tags, [])
    end

    assert :ok = ExUnit.Filters.eval([], filters, %{test: :offline}, [])
    spacy = ModelSuites.exclusions(%{"OBSCURA_SPACY_MODEL_DIR" => "/local/spacy"})
    assert :ok = ExUnit.Filters.eval([], spacy, %{spacy_model: true}, [])
    assert {:excluded, _} = ExUnit.Filters.eval([], spacy, %{real_model: true}, [])
  end

  test "a profile-specific run isolates NER from native and experimental assets" do
    assert [:real_model] = ModelSuites.select!(:integration, ["--profile", "ner"])
    assert [:spacy_model] = ModelSuites.select!(:integration, ["--profile", "efficient"])

    for tag <- ModelSuites.select!(:integration, []) do
      assert {:excluded, _} =
               ExUnit.Filters.eval([tag], ModelSuites.exclusions(%{}), %{experimental: true}, [])
    end
  end

  test "NER uses a compiled backend and rejects slow evaluator fallback before inference" do
    assert :exla = ModelSuites.ner_backend!(%{"OBSCURA_REAL_MODEL" => "1"})
    assert :emlx = ModelSuites.ner_backend!(%{"OBSCURA_REAL_MODEL_BACKEND" => "emlx"})

    for backend <- ["binary", "default", "typo", "emily"] do
      assert_raise Mix.Error, ~r/OBSCURA_REAL_MODEL_BACKEND/, fn ->
        ModelSuites.check_selected!([:real_model], %{"OBSCURA_REAL_MODEL_BACKEND" => backend})
      end
    end
  end

  test "native and Python-original Privacy Filter accept EMLX" do
    env = %{"OBSCURA_PRIVACY_FILTER_BACKEND" => "emlx"}
    assert :emlx = ModelSuites.privacy_backend!(:privacy_filter, env)

    assert :emlx = ModelSuites.privacy_backend!(:privacy_filter_parity, env)
    assert :emlx = ModelSuites.privacy_backend!(:privacy_filter_parity, %{})

    assert :binary =
             ModelSuites.privacy_backend!(:privacy_filter_parity, %{
               "OBSCURA_PRIVACY_FILTER_BACKEND" => "binary"
             })
  end

  test "unsupported or ambiguous selections cannot silently run the default suite" do
    assert_raise Mix.Error, ~r/--profile/, fn ->
      ModelSuites.select!(:integration, ["--profile", "fast"])
    end

    for args <- [
          [],
          ["--suite", "unknown"],
          ["--suite", "gliner_ortex", "--suite", "gliner_native"]
        ] do
      assert_raise Mix.Error, ~r/--suite/, fn -> ModelSuites.select!(:experimental, args) end
    end

    assert_raise Mix.Error, ~r/--suite/, fn ->
      ModelSuites.check_selected!([:experimental], %{})
    end
  end

  @tag :tmp_dir
  test "explicit missing assets never fall back to the installed copies", %{tmp_dir: dir} do
    on_exit(fn -> File.rm_rf!(dir) end)

    assert_raise Mix.Error, ~r/OBSCURA_SPACY_MODEL_DIR/, fn ->
      ModelSuites.check_selected!([:spacy_model], %{"OBSCURA_SPACY_MODEL_DIR" => dir})
    end

    assert_raise Mix.Error, ~r/oracles.safetensors/, fn ->
      ModelSuites.check_selected!([:gliner_spikes], %{"OBSCURA_GLINER_NATIVE_SPIKE_DIR" => dir})
    end
  end

  @tag :tmp_dir
  test "model-specific GLiNER suites reject missing exports before invoking native code", %{
    tmp_dir: dir
  } do
    on_exit(fn -> File.rm_rf!(dir) end)

    for {suite, variable} <- [
          {"gliner_knowledgator", "OBSCURA_GLINER_MODEL_DIR"},
          {"gliner_urchade", "OBSCURA_GLINER_URCHADE_MODEL_DIR"},
          {"gliner_nvidia", "OBSCURA_GLINER_NVIDIA_MODEL_DIR"},
          {"gliner_native", "OBSCURA_GLINER_NATIVE_MODEL_DIR"}
        ] do
      tags = ModelSuites.select!(:experimental, ["--suite", suite])

      for path <- ["", "  ", dir] do
        error =
          assert_raise Mix.Error, fn -> ModelSuites.check_selected!(tags, %{variable => path}) end

        assert Exception.message(error) =~ variable
        refute Exception.message(error) =~ dir
      end
    end
  end

  @tag :tmp_dir
  test "the privacy suites reject incompatible checkpoint layouts before loading weights", %{
    tmp_dir: dir
  } do
    on_exit(fn -> File.rm_rf!(dir) end)

    env = %{
      "OBSCURA_PRIVACY_FILTER_CHECKPOINT" => dir,
      "OBSCURA_PRIVACY_FILTER_BACKEND" => "binary"
    }

    File.write!(Path.join(dir, "config.json"), "{}")
    File.touch!(Path.join(dir, "model.safetensors"))

    assert :ok = ModelSuites.check_selected!([:privacy_filter], env)

    assert_raise Mix.Error, ~r/python_original/, fn ->
      ModelSuites.check_selected!([:privacy_filter_parity], env)
    end

    File.write!(Path.join(dir, "dtypes.json"), "{}")
    File.write!(Path.join(dir, "viterbi_calibration.json"), "{}")
    assert :ok = ModelSuites.check_selected!([:privacy_filter_parity], env)

    assert_raise Mix.Error, ~r/native/, fn ->
      ModelSuites.check_selected!([:privacy_filter], env)
    end

    assert_raise Mix.Error, ~r/OBSCURA_PRIVACY_FILTER_BACKEND/, fn ->
      ModelSuites.check_selected!(
        [:privacy_filter_parity],
        Map.put(env, "OBSCURA_PRIVACY_FILTER_BACKEND", "exla")
      )
    end
  end
end
