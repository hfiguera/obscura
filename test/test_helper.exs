exclude =
  []
  |> then(fn exclude ->
    if System.get_env("OBSCURA_SPACY_MODEL_DIR"),
      do: exclude,
      else: [spacy_model: true] ++ exclude
  end)
  |> then(fn exclude ->
    if System.get_env("OBSCURA_REAL_MODEL") == "1",
      do: exclude,
      else: [real_model: true] ++ exclude
  end)
  |> then(fn exclude ->
    if System.get_env("OBSCURA_GLINER_ORTEX") == "1",
      do: exclude,
      else: [gliner_ortex: true] ++ exclude
  end)
  |> then(fn exclude ->
    if System.get_env("OBSCURA_GLINER_URCHADE_MODEL_DIR"),
      do: exclude,
      else: [gliner_urchade: true] ++ exclude
  end)
  |> then(fn exclude ->
    if System.get_env("OBSCURA_GLINER_NVIDIA_MODEL_DIR"),
      do: exclude,
      else: [gliner_nvidia: true] ++ exclude
  end)
  |> then(fn exclude ->
    if System.get_env("OBSCURA_GLINER_NATIVE_MODEL_DIR"),
      do: exclude,
      else: [gliner_native: true] ++ exclude
  end)

# Dependency compilation must not determine which levels the test suite can capture.
Logger.configure(level: :debug)
ExUnit.start(exclude: exclude)
Code.require_file("support/soak_report_fixture.exs", __DIR__)
Code.require_file("support/diagnostic_report_fixture.exs", __DIR__)
Code.require_file("support/gliner_parity_assertions.exs", __DIR__)
Code.require_file("support/telemetry_handler.exs", __DIR__)
