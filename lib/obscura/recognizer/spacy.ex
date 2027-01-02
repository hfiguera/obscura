defmodule Obscura.Recognizer.Spacy do
  @moduledoc "Experimental pinned spaCy NER recognizer using a prepared native CPU pool."
  @behaviour Obscura.Recognizer
  alias Obscura.Analyzer.ModelOutput
  alias Obscura.Internal.AdapterOptions
  alias Obscura.Spacy.Boundaries
  alias Obscura.Spacy.Serving

  @impl true
  def name, do: :spacy_cpu
  @impl true
  def supported_entities, do: [:person, :location]

  @impl true
  def analyze(text, opts) do
    with :ok <- AdapterOptions.validate(opts, :spacy_recognizer),
         {:ok, predictions} <- Serving.predict(Keyword.get(opts, :serving), text) do
      outputs =
        predictions
        |> Enum.filter(&(&1["label"] in ["PERSON", "GPE", "LOC", "FAC"]))
        |> Enum.map(fn p ->
          %{
            label: p["label"],
            start: p["byte_start"],
            end: p["byte_end"],
            score: 0.85,
            offset_unit: :byte
          }
        end)

      normalized =
        ModelOutput.normalize(text, outputs,
          include_text: Keyword.get(opts, :include_text, true),
          label_map: %{person: ["PERSON"], location: ["GPE", "LOC", "FAC"]},
          unknown_labels: :error
        )

      # Runtimes prepared before an upgrade can still carry the v1 atom.
      case {normalized, Keyword.get(opts, :boundary_policy)} do
        {{:ok, results}, policy} when policy in [:efficient_v1, :efficient_v2] ->
          {:ok, Boundaries.normalize(text, results)}

        {other, _} ->
          other
      end
    end
  end
end
