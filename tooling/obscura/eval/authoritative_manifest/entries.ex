defmodule Obscura.Eval.AuthoritativeManifest.Entries do
  @moduledoc false

  alias Obscura.Eval.AuthoritativeManifest.Reports
  alias Obscura.Eval.RuntimeMetadata

  def build_entry(
        report,
        report_path,
        markdown_path,
        descriptor,
        reports_dir,
        repetitions,
        opts
      ) do
    dataset = report["dataset"]
    split = get_in(dataset, ["template_split", "name"]) || "all"
    basename = "#{descriptor.name}__#{dataset["name"]}__#{split}"
    json_destination = Path.join(reports_dir, basename <> ".json")
    markdown_destination = Path.join(reports_dir, basename <> ".md")
    json_body = Reports.authoritative_report_json(report)

    entry =
      %{
        "id" => "#{descriptor.name}:#{dataset["name"]}:#{split}",
        "status" => "authoritative",
        "stable_profile" => Atom.to_string(descriptor.name),
        "resolved_profile" => Atom.to_string(descriptor.implementation_profile),
        "source_commit" => get_in(report, ["source", "source_commit"]) || report["git_sha"],
        "dirty_worktree" => source_dirty_worktree(report),
        "generated_at" => Reports.file_timestamp(report_path),
        "source_report_timestamp" => report["timestamp"],
        "command" => Keyword.fetch!(opts, :command),
        "dataset" => dataset_metadata(dataset),
        "entity_policy" => entity_policy(report),
        "runtime" => runtime_metadata(report, opts),
        "models" => %{
          "report" => report["model"] || %{},
          "immutable_revisions" => stringify_map(Keyword.get(opts, :model_revisions, %{}))
        },
        "asset_hashes" => stringify_map(Keyword.get(opts, :asset_hashes, %{})),
        "dependencies" => report["dependencies"] || RuntimeMetadata.dependency_versions(),
        "environment" => environment_metadata(opts),
        "metrics" => selected_metrics(report),
        "repetitions" => %{
          "warmup" => Keyword.get(opts, :warmup, 0),
          "measured_runs" => length(repetitions),
          "concurrency" => Keyword.get(opts, :concurrency, 1),
          "runs" => repetitions
        },
        "limitations" => List.wrap(report["limitations"]) ++ Keyword.get(opts, :limitations, []),
        "files" => %{
          "json" =>
            Reports.relative_to_manifest(json_destination, Keyword.fetch!(opts, :manifest_path)),
          "markdown" =>
            Reports.relative_to_manifest(
              markdown_destination,
              Keyword.fetch!(opts, :manifest_path)
            ),
          "json_sha256" => Reports.sha256_binary(json_body),
          "markdown_sha256" =>
            markdown_path |> Reports.normalized_markdown() |> Reports.sha256_binary()
        }
      }
      |> maybe_put_protocol(report)

    {:ok, entry, %{json: json_destination, json_body: json_body, markdown: markdown_destination}}
  end

  defp maybe_put_protocol(entry, %{"comparison_protocol" => protocol})
       when is_map(protocol),
       do: Map.put(entry, "protocol", protocol)

  defp maybe_put_protocol(entry, _report), do: entry

  defp source_dirty_worktree(report) do
    case get_in(report, ["source", "dirty_worktree"]) do
      value when is_boolean(value) -> value
      _missing -> dirty_worktree?()
    end
  end

  def build_external_entry(
        report,
        report_path,
        markdown_path,
        reports_dir,
        repetitions,
        opts
      ) do
    dataset = report["dataset"]
    split = get_in(dataset, ["template_split", "name"]) || "all"
    baseline_id = Keyword.get(opts, :baseline_id, "presidio_spacy_en_core_web_lg")
    protocol_id = get_in(report, ["comparison_protocol", "id"])
    basename = "external__#{baseline_id}__#{protocol_id}__#{dataset["name"]}__#{split}"
    json_destination = Path.join(reports_dir, basename <> ".json")
    markdown_destination = Path.join(reports_dir, basename <> ".md")
    json_body = Reports.external_report_json(report)

    entry = %{
      "id" => "external:#{baseline_id}:#{protocol_id}:#{dataset["name"]}:#{split}",
      "status" => "authoritative",
      "entry_type" => "external_baseline",
      "system" => "presidio",
      "adapter" => report["adapter"],
      "source_commit" => report["git_sha"] || git_sha(),
      "dirty_worktree" => dirty_worktree?(),
      "generated_at" => Reports.file_timestamp(report_path),
      "source_report_timestamp" => report["timestamp"],
      "command" => Keyword.get(opts, :command, report["command"]),
      "dataset" => external_dataset_metadata(dataset),
      "entity_policy" => report["entity_mapping"],
      "protocol" => report["comparison_protocol"],
      "runtime" => %{"backend" => report["runtime_backend"]},
      "models" => %{"report" => report["model"]},
      "asset_hashes" => report["artifacts"] || %{},
      "dependencies" => report["dependencies"],
      "environment" => report["environment"],
      "metrics" => external_selected_metrics(report),
      "repetitions" => %{
        "warmup" => Keyword.get(opts, :warmup, 1),
        "measured_runs" => length(repetitions),
        "concurrency" => Keyword.get(opts, :concurrency, 1),
        "runs" => repetitions
      },
      "limitations" => List.wrap(report["limitations"]) ++ Keyword.get(opts, :limitations, []),
      "files" => %{
        "json" =>
          Reports.relative_to_manifest(json_destination, Keyword.fetch!(opts, :manifest_path)),
        "markdown" =>
          Reports.relative_to_manifest(markdown_destination, Keyword.fetch!(opts, :manifest_path)),
        "json_sha256" => Reports.sha256_binary(json_body),
        "markdown_sha256" =>
          markdown_path |> Reports.normalized_markdown() |> Reports.sha256_binary()
      }
    }

    {:ok, entry, %{json: json_destination, json_body: json_body, markdown: markdown_destination}}
  end

  defp external_dataset_metadata(dataset) do
    Map.take(dataset, [
      "name",
      "version",
      "sample_count",
      "source",
      "sha256",
      "sample_ids_sha256",
      "template_split",
      "requested_entities"
    ])
  end

  defp external_selected_metrics(report) do
    selected_metrics(report)
  end

  defp dataset_metadata(dataset) do
    source = dataset["source"]

    %{
      "name" => dataset["name"],
      "version" => dataset["version"],
      "sample_count" => dataset["sample_count"],
      "source" => source,
      "sha256" => Reports.sha256(source),
      "template_split" => dataset["template_split"],
      "requested_entities" => dataset["requested_entities"]
    }
  end

  defp selected_metrics(report) do
    metrics = report["metrics"]

    Map.take(metrics, [
      "precision",
      "recall",
      "f1",
      "f2",
      "true_positives",
      "false_positives",
      "false_negatives",
      "wrong_entity_type",
      "offset_mismatches",
      "unsupported_expected_spans",
      "output_fingerprint_sha256",
      "span_iou"
    ])
    |> Map.update("span_iou", %{}, &Map.drop(&1, ["examples"]))
    |> Map.put("latency", report["latency"])
    |> Map.put("per_entity", report["per_entity"] || %{})
  end

  defp entity_policy(report) do
    %{
      "mapping" => report["entity_mapping"] || %{},
      "requested_entities" => get_in(report, ["dataset", "requested_entities"]) || [],
      "unsupported_entity_counts" =>
        get_in(report, ["dataset", "unsupported_entity_counts"]) || %{}
    }
  end

  defp runtime_metadata(report, opts) do
    %{
      "backend" => report["runtime_backend"] || %{},
      "stage_latency" => report["stage_latency"] || %{},
      "compile" => %{
        "batch_size" => Keyword.get(opts, :compile_batch_size),
        "sequence_length" => Keyword.get(opts, :compile_sequence_length)
      }
    }
  end

  defp environment_metadata(opts) do
    %{
      "elixir" => System.version(),
      "otp" => to_string(:erlang.system_info(:otp_release)),
      "os" => inspect(:os.type()),
      "architecture" => to_string(:erlang.system_info(:system_architecture)),
      "schedulers" => :erlang.system_info(:schedulers_online),
      "hardware_label" => Keyword.get(opts, :hardware_label, "unspecified"),
      "os_version" => Keyword.get(opts, :os_version, "unspecified"),
      "cpu" => Keyword.get(opts, :cpu, "unspecified"),
      "memory_bytes" => Keyword.get(opts, :memory_bytes, "unspecified"),
      "accelerator" => Keyword.get(opts, :accelerator, "unspecified")
    }
  end

  defp stringify_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp git_sha do
    case System.cmd("git", ["rev-parse", "--short", "HEAD"], stderr_to_stdout: true) do
      {sha, 0} -> String.trim(sha)
      _other -> "unknown"
    end
  end

  defp dirty_worktree? do
    case System.cmd("git", ["status", "--porcelain", "--untracked-files=no"],
           stderr_to_stdout: true
         ) do
      {"", 0} -> false
      {_output, 0} -> true
      _other -> true
    end
  end
end
