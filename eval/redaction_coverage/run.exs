defmodule RedactionCoverageBenchmark do
  @moduledoc false

  alias Obscura.Eval.Operational.Dataset
  alias Obscura.Eval.RedactionCoverage
  alias Obscura.Profile

  def main(args) do
    {opts, []} =
      OptionParser.parse!(args,
        strict: [profile: :keep, dataset: :keep, output: :string, with_precision: :boolean]
      )

    profiles = select(opts, :profile, Profile.names())
    datasets = select(opts, :dataset, Dataset.names()) |> Enum.map(&load!/1)
    output = Keyword.get(opts, :output, "eval/reports/redaction-coverage.json")

    precision? = Keyword.get(opts, :with_precision, false)

    report = %{
      schema_version: 1,
      protocol: "default_redaction_coverage_v1",
      source_revision: revision(),
      elixir: System.version(),
      otp: System.otp_release(),
      architecture: to_string(:erlang.system_info(:system_architecture)),
      datasets: Map.new(datasets, &{&1.name, dataset_metadata(&1)}),
      profiles: Map.new(profiles, &{&1, measure(&1, datasets, precision?)})
    }

    File.mkdir_p!(Path.dirname(output))
    File.write!(output, Jason.encode!(report, pretty: true) <> "\n")
    IO.puts("Wrote #{output}")
  end

  defp select(opts, key, allowed) do
    case Keyword.get_values(opts, key) do
      [] ->
        allowed

      names ->
        names
        |> Enum.uniq()
        |> Enum.map(fn name ->
          Enum.find(allowed, &(Atom.to_string(&1) == name)) || Mix.raise("Unknown #{key}")
        end)
    end
  end

  defp revision do
    {sha, 0} = System.cmd("git", ["rev-parse", "HEAD"])
    String.trim(sha)
  end

  defp load!(name) do
    case Dataset.load(name) do
      {:ok, data} -> data
      {:error, _reason} -> Mix.raise("Cannot load or verify #{name}")
    end
  end

  defp dataset_metadata(data) do
    data.selection["dataset"]
    |> Map.take(~w(name version sha256 sample_count sample_ids_sha256))
    |> Map.put("selection_sha256", data.selection_sha256)
    |> Map.put("common_entities", data.selection["entity_policy"]["entities"])
  end

  defp measure(profile, datasets, precision?) do
    IO.puts("Preparing #{profile} offline")

    case Profile.prepare(profile, offline: true, emily_fallback: :raise) do
      {:ok, runtime} ->
        try do
          %{
            implementation: runtime.implementation_profile,
            requested_entities: Keyword.fetch!(runtime.analyzer_options, :entities),
            runtime: runtime_metadata(runtime),
            results: Map.new(datasets, &{&1.name, measure_dataset(runtime, &1, precision?)})
          }
        after
          if runtime.resources[:spacy], do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
        end

      {:error, diagnostic} ->
        Mix.raise("Cannot prepare #{profile} (#{diagnostic.code})")
    end
  end

  defp measure_dataset(runtime, data, precision?) do
    IO.puts("Redacting #{length(data.samples)} documents in #{data.name} with #{runtime.profile}")

    case RedactionCoverage.run(data.samples, runtime) do
      {:ok, result} ->
        common = Enum.map(data.selection["entity_policy"]["entities"], &String.to_existing_atom/1)
        IO.inspect(result.total, label: "#{runtime.profile} #{data.name}")
        coverage = Map.put(result, :common_entities, RedactionCoverage.subset(result, common))

        if precision? do
          case RedactionCoverage.precision(data.samples, runtime, common) do
            {:ok, metrics} ->
              Map.put(coverage, :common_precision, metrics)

            {:error, _reason} ->
              Mix.raise("Analysis failed for #{runtime.profile} on #{data.name}")
          end
        else
          coverage
        end

      {:error, _reason} ->
        Mix.raise("Redaction failed for #{runtime.profile} on #{data.name}")
    end
  end

  defp runtime_metadata(%{profile: :fast}), do: %{backend: :beam, device: :cpu}

  defp runtime_metadata(%{profile: :efficient, backend_metadata: metadata}) do
    Map.take(metadata, [:backend, :model, :model_version, :workers, :protocol_version])
  end

  defp runtime_metadata(runtime) do
    Map.new(runtime.resources, fn {role, serving} ->
      {:hf, model, model_opts} = serving.model_spec.model
      {:hf, tokenizer, tokenizer_opts} = serving.model_spec.tokenizer

      {role,
       %{
         model: model,
         model_revision: model_opts[:revision],
         tokenizer: tokenizer,
         tokenizer_revision: tokenizer_opts[:revision],
         sequence_length: serving.sequence_length,
         backend:
           Map.take(serving.backend_metadata, [
             :actual_backend,
             :actual_device,
             :fallback_occurred
           ])
       }}
    end)
  end
end

RedactionCoverageBenchmark.main(System.argv())
