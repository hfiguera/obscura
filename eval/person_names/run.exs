defmodule PersonBenchmark do
  @moduledoc false
  alias Obscura.Eval.Operational.Dataset

  def run([output | names]) do
    profiles = Obscura.Profile.names()

    selected =
      if names == [],
        do: profiles,
        else:
          Enum.map(names, fn name ->
            Enum.find([:default | profiles], &(to_string(&1) == name)) || raise "unknown profile"
          end)

    datasets =
      case System.get_env("OBSCURA_RELEASE_GRETEL") do
        nil -> datasets(System.get_env("GRETEL_HELDOUT"))
        path -> datasets(nil) ++ [{:gretel, gretel(path, :all)}]
      end

    File.mkdir_p!(output)

    for profile <- selected do
      runtime = if profile != :default, do: prepare(profile)

      try do
        opts = [conflict_strategy: :none, include_text: false, telemetry: false]
        opts = if runtime, do: [profile: runtime] ++ opts, else: opts
        for sample <- Enum.take(elem(hd(datasets), 1), 10), do: observe(sample.text, opts)

        for {name, samples} <- datasets do
          IO.puts("#{profile} #{name} #{length(samples)}")

          rows =
            for sample <- samples do
              {us, {predictions, items}} = :timer.tc(fn -> observe(sample.text, opts) end)

              [
                spans(sample.spans),
                spans(predictions),
                Enum.map(items, &[&1.source_byte_start, &1.source_byte_end]),
                us
              ]
            end

          digest =
            :crypto.hash(:sha256, Jason.encode!(Enum.map(samples, & &1.text))) |> Base.encode16()

          File.write!(Path.join(output, "#{profile}-#{name}.json"), Jason.encode!([digest, rows]))
        end
      after
        if profile == :efficient, do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
      end
    end
  end

  defp datasets(nil) do
    frozen =
      for name <- Dataset.names() do
        {:ok, data} = Dataset.load(name)
        {name, data.samples}
      end

    frozen ++ [{:controls, controls()}]
  end

  defp datasets(path), do: [{:gretel_cues, gretel(path, :cues)}]

  defp gretel(path, selection) do
    bytes = File.read!(path)
    manifest = File.read!("eval/efficient/accuracy-selection.json") |> Jason.decode!()
    expected = manifest["splits"]["heldout"]["prepared_sha256"]
    ^expected = Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

    # Select by text alone, independently of both recognizer implementations.
    cue =
      ~r/\b(?:full\s+name|name\s+is|follow\s+up\s+with|assistant\s+to|calls?\s+me|says|starring)\b/iu

    for row <- Jason.decode!(bytes, strings: :copy),
        selection == :all or Regex.match?(cue, row["text"]) do
      spans =
        for span <- row["expected"] do
          %{entity: span["entity"], byte_start: span["byte_start"], byte_end: span["byte_end"]}
        end

      %{text: row["text"], spans: spans}
    end
  end

  defp prepare(profile) do
    {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)

    if profile in [:balanced, :accurate] do
      for {_role, model} <- runtime.resources do
        %{actual_backend: :emily, actual_device: :gpu, fallback_occurred: false} =
          model.backend_metadata
      end
    end

    runtime
  end

  defp spans(results), do: Enum.map(results, &[&1.entity, &1.byte_start, &1.byte_end])

  defp observe(text, opts) do
    {:ok, candidates} = Obscura.analyze(text, opts)
    {:ok, %{status: :ran, items: items}} = Obscura.anonymize(text, candidates, telemetry: false)
    {Obscura.Conflict.resolve(candidates, :default), items}
  end

  defp controls do
    names = [
      "Maya Chen",
      "José García",
      "Élodie Roy",
      "Ana de la Cruz",
      "Cora J. Park",
      "Anne-Marie O’Neill",
      "Linh Nguyễn",
      "Zoë van der Meer"
    ]

    positive =
      for prefix <- ["My name is ", "Follow up with ", "assistant to ", "Full name: "],
          name <- names,
          tail <- [
            "",
            ".",
            "!",
            " and I need help",
            " works here",
            "\nEmail: ",
            " Phone: ",
            " but"
          ],
          do: %{
            text: prefix <> name <> tail,
            spans: [
              %{
                entity: :person,
                byte_start: byte_size(prefix),
                byte_end: byte_size(prefix <> name)
              }
            ]
          }

    negative =
      for prefix <- ["My name is ", "Follow up with ", "Full name: ", "assistant to "],
          value <- [
            "Not Available",
            "Customer Support",
            "North Ridge Bank",
            "Acme LLC",
            "Unknown",
            "Human Resources",
            "Technical Support",
            "Test Account"
          ],
          tail <- [".", ""],
          do: %{text: prefix <> value <> tail, spans: []}

    positive ++ negative
  end
end

PersonBenchmark.run(System.argv())
