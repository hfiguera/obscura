defmodule Obscura.Eval.AuthoritativeManifest do
  @moduledoc """
  Promotion and integrity validation for authoritative benchmark reports.

  Generated reports remain under `eval/reports`. Promotion copies a validated
  JSON/Markdown pair into `eval/authoritative/reports` and records reproducible
  metadata plus SHA-256 hashes in the authoritative manifest.
  """

  alias Obscura.Eval.AuthoritativeManifest.Entries
  alias Obscura.Eval.AuthoritativeManifest.Repetitions
  alias Obscura.Eval.AuthoritativeManifest.Reports
  alias Obscura.Eval.AuthoritativeManifest.Validation

  @schema_version 1
  @required_entry_fields ~w(id status stable_profile resolved_profile source_commit dirty_worktree generated_at source_report_timestamp command dataset entity_policy runtime models asset_hashes dependencies environment metrics repetitions limitations files)
  @required_external_entry_fields ~w(id status entry_type system adapter source_commit dirty_worktree generated_at source_report_timestamp command dataset entity_policy protocol runtime models asset_hashes dependencies environment metrics repetitions limitations files)

  @doc """
  Returns the default project manifest path.
  """
  @spec path() :: Path.t()
  def path, do: Path.expand("eval/authoritative/manifest.json")

  @doc """
  Loads and validates an authoritative manifest.
  """
  @spec load(Path.t()) :: {:ok, map()} | {:error, term()}
  def load(manifest_path \\ path()) do
    with {:ok, body} <- File.read(manifest_path),
         {:ok, manifest} <- Jason.decode(body),
         :ok <- validate(manifest) do
      {:ok, manifest}
    else
      {:error, reason} -> {:error, {:invalid_authoritative_manifest, manifest_path, reason}}
    end
  end

  @doc """
  Validates manifest schema and entry uniqueness.
  """
  @spec validate(map()) :: :ok | {:error, term()}
  def validate(%{"schema_version" => @schema_version, "reports" => reports})
      when is_list(reports) do
    with :ok <- validate_unique_ids(reports) do
      validate_entries(reports)
    end
  end

  def validate(_manifest), do: {:error, :invalid_authoritative_manifest_schema}

  @doc """
  Promotes a generated JSON/Markdown report pair.

  Required options are `:stable_profile`, `:command`, `:model_revisions`, and
  `:asset_hashes` for model-backed profiles. Tests may override
  `:manifest_path` and `:reports_dir`.
  """
  @spec promote(Path.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def promote(report_path, opts) when is_binary(report_path) and is_list(opts) do
    manifest_path = Keyword.get(opts, :manifest_path, path())
    reports_dir = Keyword.get(opts, :reports_dir, Path.expand("eval/authoritative/reports"))

    with {:ok, descriptor} <- Validation.fetch_stable_profile(opts),
         {:ok, report, markdown_path} <- Reports.load_report_pair(report_path),
         :ok <- Validation.validate_report(report, report_path, markdown_path, descriptor, opts),
         {:ok, repetitions} <- Repetitions.load_repetitions(report_path, report, descriptor, opts),
         {:ok, manifest} <- load(manifest_path),
         {:ok, entry, destinations} <-
           Entries.build_entry(
             report,
             report_path,
             markdown_path,
             descriptor,
             reports_dir,
             repetitions,
             Keyword.put(opts, :manifest_path, manifest_path)
           ),
         :ok <- Reports.copy_reports(markdown_path, destinations, opts) do
      put_entry(manifest, entry, manifest_path)
    end
  end

  @doc """
  Promotes a fingerprinted external baseline report.

  External baselines are intentionally separate from stable Obscura profiles.
  At least two measured reports are required.
  """
  @spec promote_external(Path.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def promote_external(report_path, opts) when is_binary(report_path) and is_list(opts) do
    manifest_path = Keyword.get(opts, :manifest_path, path())
    reports_dir = Keyword.get(opts, :reports_dir, Path.expand("eval/authoritative/reports"))

    with {:ok, report, markdown_path} <- Reports.load_report_pair(report_path),
         :ok <- Validation.validate_external_report(report, report_path, markdown_path),
         {:ok, repetitions} <- Repetitions.load_external_repetitions(report_path, report, opts),
         :ok <- Repetitions.require_external_repetitions(repetitions),
         {:ok, manifest} <- load(manifest_path),
         {:ok, entry, destinations} <-
           Entries.build_external_entry(
             report,
             report_path,
             markdown_path,
             reports_dir,
             repetitions,
             Keyword.put(opts, :manifest_path, manifest_path)
           ),
         :ok <- Reports.copy_external_reports(markdown_path, destinations, opts) do
      put_entry(manifest, entry, manifest_path)
    end
  end

  @doc """
  Verifies all promoted report hashes and manifest structure.
  """
  @spec verify(Path.t()) :: :ok | {:error, term()}
  def verify(manifest_path \\ path()) do
    with {:ok, manifest} <- load(manifest_path) do
      verify_entries(manifest["reports"], manifest_path)
    end
  end

  defp put_entry(manifest, entry, manifest_path) do
    reports = [entry | Enum.reject(manifest["reports"], &(&1["id"] == entry["id"]))]
    updated = Map.put(manifest, "reports", Enum.sort_by(reports, & &1["id"]))

    with :ok <- File.write(manifest_path, Jason.encode!(updated, pretty: true) <> "\n") do
      {:ok, entry}
    end
  end

  defp verify_entry_files(entry, manifest_path) do
    files = entry["files"]
    root = Path.dirname(manifest_path)
    json = Path.expand(files["json"], root)
    markdown = Path.expand(files["markdown"], root)

    cond do
      not File.regular?(json) ->
        {:error, {:missing_authoritative_report, json}}

      not File.regular?(markdown) ->
        {:error, {:missing_authoritative_report, markdown}}

      Reports.sha256(json) != files["json_sha256"] ->
        {:error, {:report_hash_mismatch, json}}

      Reports.sha256(markdown) != files["markdown_sha256"] ->
        {:error, {:report_hash_mismatch, markdown}}

      true ->
        :ok
    end
  end

  defp verify_entries(reports, manifest_path) do
    Enum.reduce_while(reports, :ok, &verify_entry(&1, &2, manifest_path))
  end

  defp verify_entry(entry, :ok, manifest_path) do
    case verify_entry_files(entry, manifest_path) do
      :ok -> {:cont, :ok}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  defp validate_unique_ids(reports) do
    ids = Enum.map(reports, & &1["id"])
    if ids == Enum.uniq(ids), do: :ok, else: {:error, :duplicate_authoritative_report_ids}
  end

  defp validate_entries(reports) do
    Enum.find_value(reports, :ok, fn entry ->
      required =
        if entry["entry_type"] == "external_baseline",
          do: @required_external_entry_fields,
          else: @required_entry_fields

      case Enum.reject(required, &Map.has_key?(entry, &1)) do
        [] -> false
        missing -> {:error, {:missing_authoritative_entry_fields, entry["id"], missing}}
      end
    end)
  end
end
