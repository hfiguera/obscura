defmodule Obscura.Eval.AuthoritativeManifest.Validation do
  @moduledoc false

  alias Obscura.Profile

  @sensitive_value_keys ~w(text value raw_text source_text)
  def fetch_stable_profile(opts) do
    case Keyword.fetch(opts, :stable_profile) do
      {:ok, profile} -> Profile.fetch(profile)
      :error -> {:error, :missing_stable_profile}
    end
  end

  def validate_report(report, report_path, markdown_path, descriptor, opts) do
    with :ok <- validate_not_skipped(report),
         :ok <- validate_not_fake(report),
         :ok <- validate_profile(report, descriptor),
         :ok <- validate_metrics(report),
         :ok <- validate_markdown_metrics(report, markdown_path),
         :ok <- validate_dataset(report, report_path),
         :ok <- validate_portable_command(%{"command" => Keyword.fetch!(opts, :command)}),
         :ok <- validate_model_evidence(descriptor, report, opts),
         :ok <- validate_output_fingerprint(descriptor, report),
         :ok <- validate_source_evidence(descriptor, report) do
      validate_no_raw_values(report)
    end
  end

  def validate_external_report(report, report_path, markdown_path) do
    with :ok <- validate_not_skipped(report),
         :ok <- validate_not_fake(report),
         :ok <- validate_external_identity(report),
         :ok <- validate_metrics(report),
         :ok <- validate_markdown_metrics(report, markdown_path),
         :ok <- validate_dataset(report, report_path),
         :ok <- validate_portable_command(report),
         :ok <- validate_external_protocol(report),
         :ok <- validate_external_dependencies(report),
         :ok <- validate_external_environment(report) do
      validate_no_raw_values(report)
    end
  end

  defp validate_external_identity(%{
         "status" => "complete",
         "external_baseline" => true,
         "gold_derived" => false,
         "adapter" => adapter,
         "profile" => "presidio_spacy_en_core_web_lg"
       })
       when is_binary(adapter) and adapter != "",
       do: :ok

  defp validate_external_identity(_report), do: {:error, :invalid_external_baseline_identity}

  defp validate_portable_command(%{"command" => command}) when is_binary(command) do
    unix_absolute? = Regex.match?(~r/(?:^|\s|=)\//, command)
    windows_absolute? = Regex.match?(~r/(?:^|\s|=)[A-Za-z]:[\\\/]/, command)

    if unix_absolute? or windows_absolute?,
      do: {:error, :report_command_contains_absolute_path},
      else: :ok
  end

  defp validate_portable_command(_report), do: {:error, :missing_report_command}

  defp validate_external_protocol(%{
         "comparison_protocol" => %{
           "id" => id,
           "selection_sha256" => selection,
           "protocol_sha256" => protocol,
           "sample_ids_sha256" => sample_ids,
           "entity_policy_sha256" => entity_policy,
           "scoring_sha256" => scoring
         }
       }) do
    hashes = [selection, protocol, sample_ids, entity_policy, scoring]

    if is_binary(id) and id != "" and Enum.all?(hashes, &sha256?/1),
      do: :ok,
      else: {:error, :incomplete_external_protocol_evidence}
  end

  defp validate_external_protocol(_report),
    do: {:error, :incomplete_external_protocol_evidence}

  defp validate_external_dependencies(%{
         "dependencies" => %{
           "python" => python,
           "lock_sha256" => lock_sha,
           "packages" => packages
         }
       })
       when is_binary(python) and is_map(packages) do
    required = ~w(presidio-analyzer presidio-evaluator spacy en_core_web_lg)

    if sha256?(lock_sha) and
         Enum.all?(required, &(is_binary(packages[&1]) and packages[&1] != "not-installed")),
       do: :ok,
       else: {:error, :incomplete_external_dependency_evidence}
  end

  defp validate_external_dependencies(_report),
    do: {:error, :incomplete_external_dependency_evidence}

  defp validate_external_environment(%{
         "environment" => environment,
         "runtime_backend" => runtime
       })
       when is_map(environment) and is_map(runtime) do
    required = ~w(hardware_label os architecture cpu memory_bytes accelerator)

    if Enum.all?(required, &present?(environment[&1])) and runtime_backend_recorded?(runtime),
      do: :ok,
      else: {:error, :incomplete_external_environment_evidence}
  end

  defp validate_external_environment(_report),
    do: {:error, :incomplete_external_environment_evidence}

  defp validate_not_skipped(%{"skip_reason" => reason}) when not is_nil(reason),
    do: {:error, {:skipped_report_not_authoritative, reason}}

  defp validate_not_skipped(%{"dataset" => %{"status" => "skipped"}}),
    do: {:error, :skipped_report_not_authoritative}

  defp validate_not_skipped(_report), do: :ok

  defp validate_not_fake(report) do
    adapter = report |> Map.get("adapter", "") |> String.downcase()
    profile = report |> Map.get("profile", "") |> String.downcase()

    if String.contains?(adapter, "fake") or profile == "nlp" do
      {:error, :fake_or_gold_derived_report_not_authoritative}
    else
      :ok
    end
  end

  defp validate_profile(report, descriptor) do
    if report["profile"] == Atom.to_string(descriptor.implementation_profile) do
      :ok
    else
      {:error,
       {:profile_mismatch, Atom.to_string(descriptor.implementation_profile), report["profile"]}}
    end
  end

  defp validate_metrics(%{"metrics" => metrics, "latency" => latency})
       when is_map(metrics) and is_map(latency) do
    required =
      ~w(precision recall f1 f2 true_positives false_positives false_negatives wrong_entity_type offset_mismatches)

    missing = Enum.reject(required, &is_number(metrics[&1]))

    cond do
      missing != [] -> {:error, {:missing_report_metrics, missing}}
      not is_number(latency["mean_ms"]) -> {:error, :missing_mean_latency}
      not is_number(latency["p95_ms"]) -> {:error, :missing_p95_latency}
      true -> :ok
    end
  end

  defp validate_metrics(_report), do: {:error, :missing_report_metrics}

  defp validate_markdown_metrics(report, markdown_path) do
    with {:ok, markdown} <- File.read(markdown_path) do
      f1 = report["metrics"]["f1"] |> :erlang.float_to_binary(decimals: 4)

      if String.contains?(markdown, "| F1 | #{f1} |") do
        :ok
      else
        {:error, {:markdown_metric_mismatch, :f1, f1}}
      end
    end
  end

  defp validate_dataset(%{"dataset" => %{"source" => source}}, _report_path)
       when is_binary(source) do
    if File.regular?(source), do: :ok, else: {:error, {:dataset_source_missing, source}}
  end

  defp validate_dataset(_report, report_path),
    do: {:error, {:missing_dataset_source, report_path}}

  defp validate_model_evidence(%Profile{required_assets: []}, _report, _opts), do: :ok

  defp validate_model_evidence(_descriptor, report, opts) do
    revisions = Keyword.get(opts, :model_revisions, %{})
    hashes = Keyword.get(opts, :asset_hashes, %{})

    cond do
      not non_empty_map?(report["model"]) ->
        {:error, :missing_report_model_metadata}

      not runtime_backend_recorded?(report["runtime_backend"]) ->
        {:error, :missing_actual_backend_metadata}

      not non_empty_string_map?(revisions) ->
        {:error, :missing_immutable_model_revisions}

      not non_empty_string_map?(hashes) ->
        {:error, :missing_model_asset_hashes}

      true ->
        :ok
    end
  end

  defp validate_output_fingerprint(
         %Profile{name: :openmed_pii},
         %{"metrics" => %{"output_fingerprint_sha256" => fingerprint}}
       )
       when is_binary(fingerprint) and byte_size(fingerprint) == 64,
       do: :ok

  defp validate_output_fingerprint(%Profile{name: :openmed_pii}, _report),
    do: {:error, :missing_accuracy_output_fingerprint}

  defp validate_output_fingerprint(_descriptor, _report), do: :ok

  defp validate_source_evidence(
         %Profile{name: :openmed_pii},
         %{
           "git_sha" => source_commit,
           "source" => %{
             "source_commit" => source_commit,
             "dirty_worktree" => false
           }
         }
       )
       when is_binary(source_commit) and source_commit != "",
       do: :ok

  defp validate_source_evidence(%Profile{name: :openmed_pii}, _report),
    do: {:error, :missing_clean_source_evidence}

  defp validate_source_evidence(_descriptor, _report), do: :ok

  defp validate_no_raw_values(report) do
    if safe_values?(report), do: :ok, else: {:error, :report_contains_raw_values}
  end

  defp safe_values?(value) when is_list(value), do: Enum.all?(value, &safe_values?/1)

  defp safe_values?(value) when is_map(value) do
    Enum.all?(value, fn {key, nested} ->
      if key in @sensitive_value_keys do
        nested in [nil, "[omitted]", "[redacted]"]
      else
        safe_values?(nested)
      end
    end)
  end

  defp safe_values?(_value), do: true

  defp non_empty_string_map?(map) when is_map(map) and map_size(map) > 0 do
    Enum.all?(map, fn {key, value} ->
      (is_atom(key) or is_binary(key)) and is_binary(value) and value != ""
    end)
  end

  defp non_empty_string_map?(_map), do: false

  defp non_empty_map?(map), do: is_map(map) and map_size(map) > 0

  defp present?(value), do: is_binary(value) and value not in ["", "unknown", "unspecified"]

  defp sha256?(value), do: is_binary(value) and Regex.match?(~r/\A[0-9a-f]{64}\z/, value)

  defp runtime_backend_recorded?(runtime) when is_map(runtime) do
    runtime
    |> nested_keys()
    |> Enum.any?(&(&1 in ["serving_backend", "actual_backend"]))
  end

  defp runtime_backend_recorded?(_runtime), do: false

  defp nested_keys(value) when is_map(value) do
    Enum.flat_map(value, fn {key, nested_value} ->
      [to_string(key) | nested_keys(nested_value)]
    end)
  end

  defp nested_keys(value) when is_list(value), do: Enum.flat_map(value, &nested_keys/1)
  defp nested_keys(_value), do: []
end
