%{
  "docs/efficient.md" => %{
    "Form fields and operator inputs" => [
      {:test, "test/obscura/profile/operator_isolation_test.exs"}
    ],
    "Install once, prepare at startup" => [
      {:test, "test/mix/tasks/obscura.efficient.install_test.exs"},
      {:opt_in, "test/obscura/spacy/real_model_test.exs",
       "Requires the verified native executable and an explicit OBSCURA_SPACY_MODEL_DIR."}
    ]
  },
  "docs/spacy-cpu.md" => %{
    "Provision local assets" => [{:test, "test/obscura/spacy/profile_test.exs"}],
    "Readiness and checks" => [{:test, "test/obscura/spacy/profile_test.exs"}],
    "Prepare and use" => [
      {:opt_in, "test/obscura/spacy/real_model_test.exs",
       "Requires the verified native executable and an explicit OBSCURA_SPACY_MODEL_DIR."}
    ],
    "Ownership and bounded admission" => [
      {:test, "test/obscura/spacy/serving_test.exs"},
      {:opt_in, "test/obscura/spacy/real_model_test.exs",
       "Requires the verified native executable and an explicit OBSCURA_SPACY_MODEL_DIR."}
    ]
  },
  "README.md" => %{
    "Obscura" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Installation" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Redact a map" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Inspect matches" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/profiles.md" => %{
    "Try the rules" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/hybrid-setup.md" => %{
    "Choose dependencies" => [{:test, "test/obscura/profile/preflight_test.exs"}],
    "Prepare once" => [
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Requires local weights and a configured backend."},
      {:test, "test/mix/tasks/obscura.profile.prepare_test.exs"}
    ],
    "Supervise the runtime" => [{:test, "test/obscura/profile/preparer_test.exs"}]
  },
  "docs/experimental.md" => %{
    "Urchade GLiNER CPU (Experimental)" => [
      {:opt_in, "test/obscura/recognizer/gliner/real_model_test.exs",
       "Requires the pinned Urchade ONNX/tokenizer/config assets plus optional Ortex and Tokenizers dependencies."}
    ],
    "OpenMed PII (Experimental)" => [
      {:opt_in, "test/obscura/privacy_filter/real_model_test.exs",
       "Requires a local OpenMed checkpoint and an explicitly configured accelerator backend."},
      {:test, "test/obscura/privacy_filter/checkpoint_test.exs"}
    ]
  },
  "docs/benchmark-status.md" => %{
    "Regression Policy" => [
      {:test, "test/obscura/eval/authoritative_manifest_test.exs"}
    ]
  },
  "docs/cli.md" => %{
    "Detect" => [{:test, "test/mix/tasks/obscura_detect_test.exs"}],
    "Redact" => [{:test, "test/mix/tasks/obscura_redact_test.exs"}],
    "Config" => [{:test, "test/mix/tasks/obscura_gen_config_test.exs"}],
    "Repository commands" => [
      {:test, "test/obscura/public_api_contract_test.exs"},
      {:test, "test/fixtures/fixture_runner_test.exs"},
      {:test, "test/obscura/eval/presidio_compatibility_test.exs"}
    ],
    "Prediction Export" => [
      {:test, "test/mix/tasks/obscura_export_predictions_test.exs"}
    ]
  },
  "docs/operators.md" => %{
    "Choosing a replacement" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Replace" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Redact" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Mask" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Secure Mode" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Deterministic Mode" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Pseudonymize" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Custom Operators" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/optional-dependencies-and-assets.md" => %{
    "Parser-Backed Phone Validation" => [
      {:test, "test/obscura/recognizer/deterministic_plus_test.exs"}
    ],
    "Bumblebee and Nx" => [
      {:test, "test/obscura/profile/preflight_test.exs"},
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Inference requires optional Nx/Bumblebee dependencies and local model assets."}
    ],
    "Emily on macOS Apple Silicon" => [
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Requires Apple Silicon, Emily, local model assets, and GPU backend proof."}
    ],
    "Experimental EMLX on Apple Silicon" => [
      {:test, "test/obscura/profile/preflight_test.exs"},
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Requires Apple Silicon, EMLX and cached model assets for offline GPU inference."},
      {:opt_in, "test/obscura/privacy_filter/real_model_test.exs",
       "Requires Apple Silicon, EMLX and a native Privacy Filter checkpoint."}
    ],
    "EXLA" => [
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Requires optional EXLA and local model assets."}
    ],
    "Explicit Runtime Preparation" => [
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Preparation intentionally loads optional model assets outside the base test suite."}
    ],
    "Urchade GLiNER Multi PII" => [
      {:opt_in, "test/obscura/recognizer/gliner/native_real_model_test.exs",
       "Requires the native Urchade export, Python reference tensors and an Apple Silicon GPU."},
      {:opt_in, "test/obscura/recognizer/gliner/urchade_coreml_test.exs",
       "Requires the pinned Urchade ONNX assets, Apple CoreML, and the conditional Ortex fork."}
    ],
    "Native Privacy Filter" => [
      {:test, "test/obscura/privacy_filter/checkpoint/setup_test.exs"},
      {:opt_in, "test/obscura/privacy_filter/real_model_test.exs",
       "Inference requires a local checkpoint and explicit accelerator backend."}
    ],
    "GLiNER, Native MLX, and Generic Ortex" => [
      {:opt_in, "test/obscura/recognizer/gliner/real_model_test.exs",
       "Requires optional Ortex/Tokenizers dependencies and local ONNX assets."}
    ]
  },
  "docs/runtime-diagnostics.md" => %{
    "Troubleshooting model setup" => [
      {:test, "test/obscura/documented_examples_test.exs"},
      {:test, "test/mix/tasks/obscura.profile.check_test.exs"}
    ]
  },
  "docs/recognizers.md" => %{
    "Hybrid mode" => [{:test, "test/obscura/recognizer/phone_hybrid_test.exs"}],
    "Parser adapter" => [
      {:test, "test/obscura/recognizer/deterministic_plus_test.exs"}
    ],
    "NER Recognizer" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Custom Modules" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Inline Patterns" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Selecting a capture group" => [{:test, "test/obscura/recognizer/pattern_capture_test.exs"}],
    "Requiring a label" => [{:test, "test/obscura/context/label_test.exs"}],
    "Custom rules with stable profiles" => [
      {:opt_in, "test/obscura/profile/custom_recognizers_test.exs",
       "The account example uses a prepared Efficient runtime with verified native assets."}
    ],
    "Deny Lists" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Allow Lists" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/model-backed-recognition.md" => %{
    "Fake Serving" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Real Local Serving" => [
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Requires model assets, optional dependencies, and an explicit backend."}
    ],
    "Optional Backend Selection" => [
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Requires the selected optional backend and local model assets."}
    ],
    "Hybrid Deterministic Plus Real NER" => [
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Accuracy evaluation requires real model inference and pinned datasets."}
    ],
    "Batch Analysis" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Artifact-Backed Model Output" => [
      {:test, "test/obscura/analyzer/artifacts_pipeline_test.exs"}
    ],
    "Analyzer-Level NLP Engine" => [
      {:opt_in, "test/obscura/recognizer/ner/real_model_test.exs",
       "Bumblebee NLP-engine execution requires optional model dependencies and assets."}
    ]
  },
  "docs/language-detection.md" => %{
    "Language Detection" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/context-enhancement.md" => %{
    "Usage" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Context Policies" => [{:test, "test/obscura/context/context_test.exs"}]
  },
  "docs/structured-redaction.md" => %{
    "Tuples" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Maps and Lists" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Field Policies" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Structs" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/vaults.md" => %{
    "Vaults" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Session Isolation" => [{:test, "test/obscura/vault/vault_test.exs"}]
  },
  "docs/pseudonymization.md" => %{
    "Replacing values with tokens" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Structured Data" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/rehydration.md" => %{
    "Restoring tokens" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/llm-workflows.md" => %{
    "Redacting LLM messages" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/streaming-rehydration.md" => %{
    "Restoring tokens in a stream" => [{:test, "test/obscura/documented_examples_test.exs"}]
  },
  "docs/logger-and-plug.md" => %{
    "Logger Helpers" => [{:test, "test/obscura/documented_examples_test.exs"}],
    "Plug-Compatible Helper" => [{:test, "test/obscura/phoenix/plug_test.exs"}],
    "Privacy-safe Phoenix request logging" => [
      {:test, "test/obscura/phoenix/logger_test.exs"}
    ],
    "Privacy-safe Phoenix socket logging" => [
      {:test, "test/obscura/phoenix/realtime_logger_test.exs"}
    ],
    "Privacy-safe Phoenix channel logging" => [
      {:test, "test/obscura/phoenix/realtime_logger_test.exs"}
    ]
  }
}
