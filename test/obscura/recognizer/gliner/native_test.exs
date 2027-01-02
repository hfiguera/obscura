defmodule Obscura.Recognizer.GLiNER.NativeTest do
  use ExUnit.Case, async: true

  alias Obscura.ConfigurationError
  alias Obscura.Recognizer.GLiNER
  alias Obscura.Recognizer.GLiNER.Native

  test "the native backend is explicit and never falls back on missing dependencies" do
    for {backend, dep, missing} <- [
          {:emlx, :emlx, EMLX},
          {"emlx", :emlx, EMLX.Backend},
          {:emily, :emily, Emily.Compiler}
        ] do
      assert {:error, {:missing_optional_dependency, ^dep}} =
               Native.build(backend: backend, dependency_checker: &(&1 != missing))
    end

    assert {:error, {:unsupported_gliner_native_backend, [:emily, :emlx]}} =
             Native.build(backend: :other)
  end

  test "the facade forwards the backend only when building a native serving" do
    assert {:error, {:missing_optional_dependency, :emlx}} =
             GLiNER.analyze("Alice",
               adapter: :native,
               backend: :emlx,
               dependency_checker: &(&1 != EMLX.Backend)
             )

    for opts <- [[], [adapter: :ortex], [adapter: :native, serving: %Native{}]] do
      assert {:error, %ConfigurationError{code: :invalid_option, option: :backend}} =
               GLiNER.analyze("Alice", [backend: :emlx] ++ opts)
    end
  end

  test "EMLX startup failure stops before loading weights or configuring Emily" do
    assert {:error, :unavailable} =
             Native.build(
               backend: :emlx,
               dependency_checker: fn _ -> true end,
               application_env_putter: fn _, _, _ -> flunk("unexpected Emily configuration") end,
               application_starter: fn :emlx -> {:error, :unavailable} end
             )
  end

  test "rejects models outside the pinned native contract before checking optional dependencies" do
    assert {:error, {:native_gliner_not_supported, :other}} = Native.build(model: :other)
  end

  test "rejects malformed shape buckets before checking optional dependencies" do
    assert {:error, {:invalid_gliner_native_shape_buckets, [{64, 32}, {48, 24}]}} =
             Native.build(shape_buckets: [{64, 32}, {48, 24}])
  end

  test "reports a missing optional dependency without loading assets" do
    assert {:error, {:missing_optional_dependency, :nx}} =
             Native.build(dependency_checker: fn _module -> false end)
  end
end
