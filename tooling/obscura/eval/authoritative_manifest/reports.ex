defmodule Obscura.Eval.AuthoritativeManifest.Reports do
  @moduledoc false

  @authoritative_report_fields ~w(adapter comparison_protocol dataset dependencies entity_mapping examples external_baseline git_sha gold_derived latency limitations model offset_mode phase profile recognizer_execution requested_profile resolved_profile run_id runtime_backend skip_reason source stage_latency status threshold_sweep timestamp)
  @authoritative_metric_fields ~w(precision recall f1 f2 strict redaction_coverage true_positives false_positives false_negatives wrong_entity_type offset_mismatches unsupported_expected_spans output_fingerprint_sha256 span_iou)
  def load_report_pair(report_path) do
    markdown_path = Path.rootname(report_path) <> ".md"

    with {:ok, body} <- File.read(report_path),
         {:ok, report} <- Jason.decode(body),
         true <- File.regular?(markdown_path) do
      {:ok, report, markdown_path}
    else
      false -> {:error, {:missing_markdown_report, markdown_path}}
      {:error, reason} -> {:error, {:invalid_report_pair, report_path, reason}}
    end
  end

  def copy_reports(markdown_source, destinations, opts) do
    force? = Keyword.get(opts, :force, false)

    with :ok <- File.mkdir_p(Path.dirname(destinations.json)),
         :ok <- ensure_destination_available(destinations.json, force?),
         :ok <- ensure_destination_available(destinations.markdown, force?),
         :ok <- File.write(destinations.json, destinations.json_body) do
      File.write(destinations.markdown, normalized_markdown(markdown_source))
    end
  end

  def copy_external_reports(markdown_source, destinations, opts) do
    copy_reports(markdown_source, destinations, opts)
  end

  def authoritative_report_json(report) do
    report
    |> Map.take(@authoritative_report_fields)
    |> Map.put("metrics", authoritative_metrics(report["metrics"] || %{}))
    |> Map.put("per_entity", report["per_entity"] || %{})
    |> Jason.encode!(pretty: true)
    |> Kernel.<>("\n")
  end

  def external_report_json(report) do
    report
    |> Map.take([
      "run_id",
      "phase",
      "status",
      "timestamp",
      "git_sha",
      "adapter",
      "profile",
      "external_baseline",
      "gold_derived",
      "model",
      "dependencies",
      "environment",
      "runtime_backend",
      "command",
      "dataset",
      "comparison_protocol",
      "entity_mapping",
      "offset_mode",
      "metrics",
      "per_entity",
      "latency",
      "limitations",
      "artifacts"
    ])
    |> Jason.encode!(pretty: true)
    |> Kernel.<>("\n")
  end

  def metric_contract(metrics), do: Map.take(metrics, @authoritative_metric_fields)

  def authoritative_metrics(metrics) do
    metrics
    |> metric_contract()
    |> Map.update("span_iou", %{}, &Map.drop(&1, ["examples"]))
  end

  defp ensure_destination_available(path, false) do
    if File.exists?(path), do: {:error, {:authoritative_report_exists, path}}, else: :ok
  end

  defp ensure_destination_available(_path, true), do: :ok

  def relative_to_manifest(path, manifest_path) do
    Path.relative_to(path, Path.dirname(manifest_path))
  end

  def sha256(path) do
    path
    |> File.stream!(1_048_576, [])
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  def sha256_binary(value) do
    :crypto.hash(:sha256, value)
    |> Base.encode16(case: :lower)
  end

  def normalized_markdown(path) do
    path
    |> File.read!()
    |> String.trim_trailing()
    |> Kernel.<>("\n")
  end

  def file_timestamp(path) do
    case File.stat(path, time: :posix) do
      {:ok, stat} ->
        stat.mtime
        |> DateTime.from_unix!()
        |> DateTime.to_iso8601()

      _error ->
        DateTime.utc_now()
        |> DateTime.truncate(:second)
        |> DateTime.to_iso8601()
    end
  end
end
