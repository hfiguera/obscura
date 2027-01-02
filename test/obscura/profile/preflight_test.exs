defmodule Obscura.Profile.PreflightTest do
  use ExUnit.Case, async: true

  alias Obscura.Diagnostic
  alias Obscura.Profile

  test "fast preflight succeeds without dependencies or assets" do
    assert {:ok, report} = Profile.preflight(:fast)
    assert report.status == :ready
    assert report.stability == :stable
    assert report.implementation_profile == :deterministic_plus
    assert report.effective_configuration.automatic_download == false
    assert report.effective_configuration.network_may_be_used == false
  end

  test "balanced preflight distinguishes an unavailable backend" do
    assert {:error, %Diagnostic{code: :backend_unavailable}, report} =
             Profile.preflight(:balanced,
               backend: :emily,
               module_checker: fn _module -> false end
             )

    assert report.status == :error
    assert report.diagnostic.code == :backend_unavailable
    refute Map.has_key?(report.diagnostic, :path)
    refute Map.has_key?(report.diagnostic, :cause)
  end

  test "experimental EMLX preflight checks both modules and reports the GPU policy" do
    for missing <- [EMLX, EMLX.Backend, EMLX.CommandQueue] do
      assert {:error, %Diagnostic{code: :backend_unavailable}, _} =
               Profile.preflight(:balanced,
                 backend: :emlx,
                 emlx_queues: 2,
                 module_checker: &(&1 != missing)
               )
    end

    assert {:ok, report} =
             Profile.preflight(:accurate,
               real_model_backend: "emlx",
               emlx_queues: 2,
               module_checker: fn _ -> true end,
               dependency_checker: fn _ -> true end,
               primary_serving: :primary,
               location_serving: :location
             )

    assert %{
             backend: :emlx,
             emlx_device: :gpu,
             emlx_queues: 2,
             emily_device: nil,
             fallback_policy: :raise
           } =
             report.effective_configuration

    assert Enum.any?(report.warnings, &String.contains?(&1, "EMLX is experimental"))

    assert {:error, %Diagnostic{code: :backend_unavailable, dependency: :emlx}, _} =
             Profile.preflight(:openmed_pii,
               backend: :emlx,
               module_checker: &(&1 != EMLX.Backend)
             )

    assert {:ok, openmed} =
             Profile.preflight(:openmed_pii,
               backend: :emlx,
               module_checker: &(&1 != EMLX.CommandQueue),
               dependency_checker: fn _ -> true end,
               privacy_filter_serving: :prepared
             )

    assert :emlx in openmed.requirements.optional_dependencies

    assert %{backend: :emlx, emlx_device: :gpu, fallback_policy: :raise} =
             openmed.effective_configuration
  end

  test "queue bounds and incompatible backends fail before any model setup" do
    for {profile, backend, count} <- [
          {:balanced, :emlx, 0},
          {:accurate, :emlx, 5},
          {:balanced, :emlx, "2"},
          {:accurate, :emily, 2},
          {:fast, :emlx, 2},
          {:openmed_pii, :emlx, 2}
        ] do
      opts = [real_model_backend: backend, emlx_queues: count]

      assert {:error,
              %Diagnostic{
                code: :profile_requirements_unsatisfied,
                metadata: %{option: :emlx_queues}
              }} = Profile.prepare(profile, opts)

      assert {:error, %Diagnostic{code: :profile_requirements_unsatisfied}, _} =
               Profile.preflight(profile, opts)
    end
  end

  test "balanced local preflight requires a reusable serving" do
    checker = fn dependency -> dependency in [:nx, :bumblebee] end

    assert {:error, %Diagnostic{code: :missing_model_asset}, report} =
             Profile.preflight(:balanced,
               dependency_checker: checker,
               backend: :default
             )

    assert report.diagnostic.asset == :primary_serving
  end

  test "stable model profiles retain third-party asset warnings" do
    checker = fn dependency -> dependency in [:nx, :bumblebee] end

    assert {:ok, balanced} =
             Profile.preflight(:balanced,
               dependency_checker: checker,
               backend: :default,
               primary_serving: :serving
             )

    assert balanced.stability == :stable
    assert Enum.any?(balanced.warnings, &String.contains?(&1, "Commercial use"))
    assert Enum.any?(balanced.warnings, &String.contains?(&1, "LDC for-profit membership"))
    assert [balanced_licensing] = balanced.requirements.asset_licensing
    assert balanced_licensing["commercial_use"] == "requires_ldc_for_profit_membership"

    assert {:ok, accurate} =
             Profile.preflight(:accurate,
               dependency_checker: checker,
               backend: :default,
               primary_serving: :primary,
               location_serving: :location
             )

    assert accurate.stability == :stable
    assert Enum.any?(accurate.warnings, &String.contains?(&1, "LDC for-profit membership"))

    assert Enum.any?(
             accurate.requirements.asset_licensing,
             &(&1["commercial_use"] == "requires_ldc_for_profit_membership")
           )
  end

  test "fast preflight contains no TNER licensing restriction" do
    assert {:ok, report} = Profile.preflight(:fast)

    assert report.requirements.asset_licensing == []
    refute Enum.any?(report.warnings, &String.contains?(&1, "LDC"))
    refute Enum.any?(report.warnings, &String.contains?(&1, "TNER"))
  end

  test "OpenMed preflight distinguishes a missing checkpoint config" do
    root = Path.join(System.tmp_dir!(), "obscura-preflight-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)

    assert {:error, %Diagnostic{code: :missing_model_config}, report} =
             Profile.preflight(:openmed_pii,
               checkpoint: root,
               dependency_checker: fn _dependency -> true end,
               backend: :default
             )

    assert report.diagnostic.code == :missing_model_config
    assert report.stability == :experimental
  end

  test "Urchade preflight reports its CPU-only experimental contract" do
    checker = fn dependency -> dependency in [:ortex, :tokenizers] end

    assert {:ok, report} =
             Profile.preflight(:hybrid_gliner_urchade,
               dependency_checker: checker,
               gliner_serving: :serving
             )

    assert report.stability == :experimental
    assert report.implementation_profile == :hybrid_gliner_urchade
    assert report.effective_configuration.backend == :ortex_cpu
    assert report.effective_configuration.network_may_be_used == false
    assert Enum.any?(report.warnings, &String.contains?(&1, "CPU-only"))
    assert Enum.any?(report.warnings, &String.contains?(&1, "lower than balanced"))
  end

  test "unknown profile produces a JSON-safe report" do
    assert {:error, %Diagnostic{code: :unknown_profile}, report} =
             Profile.preflight("missing")

    assert report.status == :error
    assert report.profile == "missing"
    assert Jason.encode!(report) =~ "unknown_profile"
  end
end
