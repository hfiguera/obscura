defmodule Obscura.Eval.AuthoritativeManifest.Repetitions do
  @moduledoc false

  alias Obscura.Eval.AuthoritativeManifest.Reports
  alias Obscura.Eval.AuthoritativeManifest.Validation

  def load_repetitions(primary_path, primary_report, descriptor, opts) do
    paths = [primary_path | Keyword.get(opts, :repetition_reports, [])] |> Enum.uniq()

    Enum.reduce_while(paths, {:ok, []}, fn path, {:ok, runs} ->
      with {:ok, report, markdown_path} <- Reports.load_report_pair(path),
           :ok <- Validation.validate_report(report, path, markdown_path, descriptor, opts),
           :ok <- validate_repetition_contract(primary_report, report) do
        run = repetition_summary(report, path, markdown_path)
        {:cont, {:ok, runs ++ [run]}}
      else
        {:error, reason} -> {:halt, {:error, {:invalid_repetition_report, path, reason}}}
      end
    end)
  end

  def load_external_repetitions(primary_path, primary_report, opts) do
    paths = [primary_path | Keyword.get(opts, :repetition_reports, [])] |> Enum.uniq()

    Enum.reduce_while(paths, {:ok, []}, fn path, {:ok, runs} ->
      with {:ok, report, markdown_path} <- Reports.load_report_pair(path),
           :ok <- Validation.validate_external_report(report, path, markdown_path),
           :ok <- validate_external_repetition_contract(primary_report, report) do
        {:cont, {:ok, runs ++ [external_repetition_summary(report, path, markdown_path)]}}
      else
        {:error, reason} -> {:halt, {:error, {:invalid_repetition_report, path, reason}}}
      end
    end)
  end

  def require_external_repetitions([_, _ | _]), do: :ok
  def require_external_repetitions(_runs), do: {:error, :insufficient_external_repetitions}

  defp validate_external_repetition_contract(primary, candidate) do
    contract = fn report ->
      %{
        adapter: report["adapter"],
        profile: report["profile"],
        dataset: Map.take(report["dataset"], ["name", "sha256", "sample_count"]),
        protocol: report["comparison_protocol"],
        metrics:
          Map.take(report["metrics"], [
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
      }
    end

    if contract.(primary) == contract.(candidate),
      do: :ok,
      else: {:error, :external_repetition_contract_mismatch}
  end

  defp external_repetition_summary(report, report_path, markdown_path) do
    repetition_summary(report, report_path, markdown_path)
    |> Map.put("protocol", report["comparison_protocol"])
    |> Map.put("environment", report["environment"])
  end

  defp validate_repetition_contract(primary, candidate) do
    contract = fn report ->
      %{
        profile: report["profile"],
        requested_profile: report["requested_profile"],
        dataset: get_in(report, ["dataset", "name"]),
        template_split: get_in(report, ["dataset", "template_split", "name"]),
        metrics:
          Map.take(report["metrics"], [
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
          ]),
        comparison_protocol: report["comparison_protocol"]
      }
    end

    if contract.(primary) == contract.(candidate),
      do: :ok,
      else: {:error, :repetition_contract_mismatch}
  end

  defp repetition_summary(report, report_path, markdown_path) do
    %{
      "generated_at" => Reports.file_timestamp(report_path),
      "source_report_timestamp" => report["timestamp"],
      "source_commit" => report["git_sha"],
      "json_sha256" => Reports.sha256(report_path),
      "markdown_sha256" => Reports.sha256(markdown_path),
      "metrics" => repetition_metrics(report["metrics"]),
      "latency" => report["latency"]
    }
  end

  defp repetition_metrics(metrics) do
    metrics
    |> Map.take([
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
  end
end
