defmodule FrozenBenchmark do
  @moduledoc false

  alias Obscura.Eval.Operational.Dataset
  alias Obscura.Profile
  alias Obscura.Spacy.Serving

  def run(args, protocol, output, measure_dataset, extra_options \\ []) do
    switches = [profile: :keep, dataset: :keep, output: :string] ++ extra_options
    {opts, []} = OptionParser.parse!(args, strict: switches)

    profiles = select(opts, :profile, Profile.names())
    datasets = select(opts, :dataset, Dataset.names()) |> Enum.map(&load!/1)
    output = Keyword.get(opts, :output, output)

    measure_selected = fn runtime, data -> measure_dataset.(runtime, data, opts) end

    report = %{
      schema_version: 1,
      protocol: protocol,
      source_revision: revision(),
      elixir: System.version(),
      otp: System.otp_release(),
      architecture: to_string(:erlang.system_info(:system_architecture)),
      datasets: Map.new(datasets, &{&1.name, dataset_metadata(&1)}),
      profiles: Map.new(profiles, &{&1, measure(&1, datasets, measure_selected)})
    }

    File.mkdir_p!(Path.dirname(output))
    File.write!(output, encode(report))
    IO.puts("Wrote #{output}")
  end

  # Atom order can differ across BEAM instances. Keep report diffs stable.
  def encode(report), do: Jason.encode!(ordered(report), pretty: true) <> "\n"

  defp ordered(map) when is_map(map) do
    map
    |> Enum.map(fn {key, value} -> {to_string(key), ordered(value)} end)
    |> Enum.sort()
    |> Jason.OrderedObject.new()
  end

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(value), do: value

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

  defp measure(profile, datasets, measure_dataset) do
    IO.puts("Preparing #{profile} offline")

    case Profile.prepare(profile, offline: true, emily_fallback: :raise) do
      {:ok, runtime} ->
        try do
          %{
            implementation: runtime.implementation_profile,
            requested_entities: Keyword.fetch!(runtime.analyzer_options, :entities),
            runtime: runtime_metadata(runtime),
            results: Map.new(datasets, &{&1.name, measure_dataset.(runtime, &1)})
          }
        after
          if runtime.resources[:spacy], do: Serving.stop(runtime.resources.spacy)
        end

      {:error, diagnostic} ->
        Mix.raise("Cannot prepare #{profile} (#{diagnostic.code})")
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
