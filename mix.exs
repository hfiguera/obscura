defmodule Obscura.MixProject do
  use Mix.Project

  @version "0.5.4"
  @source_url "https://github.com/hfiguera/obscura"
  @security_url "#{@source_url}/security/advisories/new"

  def project do
    [
      app: :obscura,
      version: @version,
      elixir: "~> 1.18",
      source_url: @source_url,
      homepage_url: @source_url,
      elixirc_paths: if(tooling?(), do: ["lib", "tooling"], else: ["lib"]),
      elixirc_options: [no_warn_undefined: optional_modules()],
      test_coverage: [ignore_modules: coverage_exclusions()],
      test_ignore_filters: [&String.starts_with?(&1, "test/support/")],
      consolidate_protocols: Mix.env() != :test,
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: if(tooling?(), do: aliases(), else: []),
      dialyzer: [
        plt_add_apps: [:mix, :credence, :credo, :ex_dna, :ex_slop]
      ],
      package: package(),
      docs: docs()
    ]
  end

  def application do
    # Repository reports and benchmarks use the Jason installed by Bumblebee
    # and Safetensors. Keep it out of the packaged application's requirements.
    apps = if tooling?(), do: [:logger, :crypto, :jason], else: [:logger, :crypto]
    [extra_applications: apps]
  end

  def cli do
    [
      preferred_envs: [
        ci: :test,
        "ci.base": :test,
        "ci.compatibility": :test,
        "ci.optional": :test,
        "test.integration": :test,
        "test.experimental": :test,
        "ci.real_model_smoke": :test
      ]
    ]
  end

  # Only lib/ ships as Elixir source on Hex. The tests for tooling/ still run.
  defp coverage_exclusions do
    if System.get_env("OBSCURA_COVER_TOOLING") == "1" do
      []
    else
      [
        ~r/^Obscura\.(Eval|Fixtures)\./,
        Mix.Tasks.Test.Integration,
        Mix.Tasks.Test.Experimental,
        Mix.Tasks.Credence,
        Mix.Tasks.ExSlop,
        Mix.Tasks.Obscura.Eval,
        Mix.Tasks.Obscura.Export.Predictions,
        Mix.Tasks.Obscura.Fixtures,
        Mix.Tasks.Obscura.Ner.Smoke,
        Mix.Tasks.Obscura.Openmed.Optimize,
        ~r/^Mix\.Tasks\.Obscura\.(Benchmarks|Operational|Presidio)\./
      ]
    end
  end

  defp tooling? do
    Mix.env() in [:dev, :test] and File.dir?(Path.join(__DIR__, "tooling"))
  end

  defp deps do
    base_deps = [
      {:telemetry, "~> 1.3"},
      {:plug, "~> 1.16", optional: true},
      {:stream_data, "~> 1.4", only: :test},
      {:phoenix, "~> 1.8", only: :test, runtime: false},
      {:nx, "~> 1.1", optional: true},
      {:bumblebee, "~> 0.8.0", optional: true},
      {:safetensors, "~> 0.2.0", optional: true},
      {:ex_phone_number, "~> 0.4.12", optional: true}
    ]

    base_deps ++
      quality_deps() ++
      real_model_deps() ++
      mlx_model_deps() ++ emlx_deps() ++ gliner_ortex_deps() ++ gliner_tokenizer_deps()
  end

  defp quality_deps do
    if compatibility_runtime?() do
      []
    else
      [
        {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
        {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
        {:ex_doc, "~> 0.35", only: [:dev, :test], runtime: false},
        {:makeup_syntect, "~> 0.2.0", only: [:dev, :test], runtime: false},
        {:ex_dna, "~> 1.5", only: [:dev, :test], runtime: false},
        {:ex_slop, "~> 0.4", only: [:dev, :test], runtime: false},
        {:credence, "~> 0.6", only: [:dev, :test], runtime: false}
      ]
    end
  end

  defp compatibility_runtime? do
    System.get_env("OBSCURA_COMPATIBILITY_RUNTIME") == "1"
  end

  defp docs do
    {manifest, _binding} = Code.eval_file("priv/obscura/public_api.exs")

    stable = Map.keys(manifest.stable) ++ manifest.stable_mix_tasks
    experimental = Map.keys(manifest.experimental) ++ manifest.experimental_mix_tasks
    documented_modules = MapSet.new(stable ++ experimental)

    guides = [
      "Getting started": ~w(README.md docs/profiles.md),
      Guides:
        ~w(docs/structured-redaction.md docs/operators.md docs/logger-and-plug.md docs/llm-workflows.md docs/cli.md),
      "Reversible redaction":
        ~w(docs/pseudonymization.md docs/rehydration.md docs/streaming-rehydration.md docs/vaults.md),
      "Model setup":
        ~w(docs/efficient.md docs/hybrid-setup.md docs/model-asset-licensing.md docs/runtime-diagnostics.md),
      Advanced:
        ~w(docs/recognizers.md docs/context-enhancement.md docs/language-detection.md docs/telemetry.md docs/optional-dependencies-and-assets.md docs/model-backed-recognition.md),
      Experimental: ~w(docs/experimental.md docs/spacy-cpu.md),
      Reference:
        ~w(RELEASE_NOTES.md docs/known-limitations.md docs/security-threat-model.md docs/benchmark-status.md docs/public-api-stability.md)
    ]

    [
      main: "readme",
      # The package omits guides, so Hex Preview's per-page links would 404.
      footer: false,
      # CoverageSpan is deliberately private. Its role is documented on the result.
      skip_undefined_reference_warnings_on: ["t:Obscura.Analyzer.Result.t/0"],
      source_url: @source_url,
      source_ref: System.get_env("OBSCURA_DOCS_SOURCE_REF", source_ref()),
      filter_modules: fn module, _metadata -> MapSet.member?(documented_modules, module) end,
      groups_for_modules: ["Stable API": stable, "Experimental API": experimental],
      groups_for_extras: guides,
      extras: Enum.flat_map(guides, &elem(&1, 1))
    ]
  end

  defp real_model_deps do
    if System.get_env("OBSCURA_REAL_MODEL") == "1" do
      [{:exla, "~> 1.1", only: [:dev, :test], optional: true}]
    else
      []
    end
  end

  defp gliner_native_backend do
    System.get_env("OBSCURA_GLINER_NATIVE_BACKEND") ||
      if System.get_env("OBSCURA_GLINER_NATIVE") == "1", do: "emily"
  end

  defp mlx_model_deps do
    if System.get_env("OBSCURA_REAL_MODEL_BACKEND") == "emily" or
         System.get_env("OBSCURA_MLX_MODEL") == "1" or
         gliner_native_backend() == "emily" do
      [{:emily, "~> 1.4", only: [:dev, :test], optional: true}]
    else
      []
    end
  end

  defp emlx_deps do
    if System.get_env("OBSCURA_REAL_MODEL_BACKEND") == "emlx" or
         System.get_env("OBSCURA_PRIVACY_FILTER_BACKEND") == "emlx" or
         gliner_native_backend() == "emlx" or
         System.get_env("OBSCURA_EMLX_MODEL") == "1" do
      [{:emlx, "~> 0.6.0", only: [:dev, :test], optional: true}]
    else
      []
    end
  end

  defp gliner_ortex_deps do
    if System.get_env("OBSCURA_GLINER_ORTEX") == "1" do
      [{:ortex, path: "vendor/ortex", only: [:dev, :test], optional: true}]
    else
      []
    end
  end

  defp gliner_tokenizer_deps do
    if System.get_env("OBSCURA_GLINER_ORTEX") == "1" or
         gliner_native_backend() in ["emily", "emlx"] do
      [{:tokenizers, "~> 0.5.1", optional: true}]
    else
      []
    end
  end

  defp aliases do
    [
      fixtures: ["obscura.fixtures"],
      "eval.smoke": ["obscura.eval --profile nlp --dataset synth_dataset_v2 --smoke"],
      "ci.authoritative_validate": ["obscura.benchmarks.verify"],
      "ci.operational_validate": ["obscura.operational.verify"],
      "ci.soak_validate": ["obscura.operational.soak.verify"],
      "ci.diagnostic_validate": ["obscura.operational.diagnostic.verify"],
      "ci.optional": [
        "cmd mix compile --warnings-as-errors",
        "cmd mix test test/obscura/recognizer/deterministic_plus_test.exs test/obscura/recognizer/ner/serving_build_test.exs test/obscura/recognizer/gliner test/obscura/privacy_filter/checkpoint_test.exs test/obscura/privacy_filter/checkpoint"
      ],
      "ci.real_model_smoke": [
        "cmd mix obscura.eval --compatibility --dataset generated_small --profile balanced --limit 3 --real-model --run-suffix ci_real_model_smoke",
        "cmd mix obscura.eval --compatibility --dataset generated_small --profile accurate --limit 3 --real-model --run-suffix ci_real_model_smoke",
        "cmd mix obscura.eval --compatibility --dataset generated_small --profile openmed_pii --limit 3 --real-model --run-suffix ci_real_model_smoke"
      ],
      "deps.check_unused": [
        "cmd env MIX_ENV=test OBSCURA_REAL_MODEL=1 OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMLX_MODEL=1 OBSCURA_GLINER_ORTEX=1 mix deps.get --only test --check-locked",
        "cmd env MIX_ENV=test OBSCURA_REAL_MODEL=1 OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMLX_MODEL=1 OBSCURA_GLINER_ORTEX=1 mix deps.unlock --check-unused"
      ],
      "ci.compatibility": [
        "cmd mix compile --warnings-as-errors",
        "cmd mix test",
        "obscura.docs.verify"
      ],
      "ci.base": [
        "hex.audit",
        "deps.check_unused",
        "format --check-formatted",
        "cmd mix compile --warnings-as-errors",
        "cmd mix test",
        "cmd mix run eval/privacy_differential/run.exs",
        "cmd mix run eval/redaction_coverage/performance.exs check",
        "obscura.fixtures",
        "obscura.fixtures --suite accuracy",
        "obscura.eval --compatibility --dataset generated_small --profile fast --limit 5 --run-suffix ci_base",
        "ci.authoritative_validate",
        "ci.operational_validate",
        "ci.soak_validate",
        "ci.diagnostic_validate",
        "credo --strict --all",
        "dialyzer",
        "ex_dna",
        "ex_slop",
        "credence",
        "obscura.docs.verify",
        "docs"
      ],
      quality: [
        "format --check-formatted",
        "credo --strict",
        "dialyzer",
        "ex_dna",
        "ex_slop",
        "credence"
      ],
      ci: [
        "ci.base"
      ]
    ]
  end

  defp package do
    [
      description: "Privacy-first PII detection and anonymization toolkit for Elixir.",
      exclude_patterns: [
        "eval/datasets",
        "native/spacy_cpu/target",
        "native/spacy_cpu/assets",
        "native/spacy_cpu/__pycache__"
      ],
      files:
        ~w(lib priv/tiktoken priv/obscura native/spacy_cpu .formatter.exs mix.exs README.md CHANGELOG.md RELEASE_NOTES.md SECURITY.md LICENSE THIRD_PARTY_NOTICES.md),
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url, "Security" => @security_url}
    ]
  end

  defp optional_modules do
    [
      Axon,
      Bumblebee,
      Bumblebee.Text,
      Credence,
      Emily,
      Emily.Backend,
      Emily.Compiler,
      EMLX,
      EMLX.Backend,
      ExPhoneNumber,
      ExPhoneNumber.Metadata,
      Nx,
      Nx.BinaryBackend,
      Nx.Defn,
      Nx.Defn.Composite,
      Nx.Tensor,
      Ortex,
      Ortex.Serving,
      Plug.Conn,
      Plug.Conn.Status,
      Safetensors,
      Safetensors.FileTensor,
      Tokenizers.Encoding,
      Tokenizers.Tokenizer
    ]
  end

  defp source_ref do
    if String.ends_with?(@version, "-dev"), do: "main", else: "v#{@version}"
  end
end
