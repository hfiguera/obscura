defmodule Obscura.NLP.BumblebeeTest do
  use ExUnit.Case, async: true

  alias Obscura.NLP.Engine
  alias Obscura.NLP.Engine.Bumblebee
  alias Obscura.Recognizer.NER
  alias Obscura.Recognizer.NER.ModelRegistry
  alias Obscura.Recognizer.NER.Serving

  # Exercise the real Nx serving boundary offline. The fixture predicts only
  # exact occurrences of Alice, with offsets relative to each input window.
  defp serving(phrase \\ "Alice") do
    {:ok, spec} = ModelRegistry.fetch(:dslim_bert_base_ner)

    inline =
      Nx.Serving.jit(&Function.identity/1, compiler: Nx.Defn.Evaluator)
      |> Nx.Serving.client_preprocessing(fn text ->
        {Nx.Batch.stack([Nx.from_binary(text, :u8)]), :bytes}
      end)
      |> Nx.Serving.client_postprocessing(fn {bytes, _metadata}, :bytes ->
        entities =
          for {first, size} <- :binary.matches(Nx.to_binary(bytes), "Alice") do
            %{label: "PER", phrase: phrase, start: first, end: first + size, score: 0.99}
          end

        %{entities: entities}
      end)

    %Serving{serving: inline, model_spec: spec}
  end

  test "single and batch artifacts preserve row identity, empty predictions and Unicode offsets" do
    opts = [nlp_engine: {Bumblebee, serving: serving(), strict_phrase_validation: true}]
    text = "Zoë met Alice"
    assert {:ok, single} = Engine.build_artifacts(text, opts)
    assert {:ok, [empty, ^single]} = Engine.build_many(["Zoë", text], opts)
    assert empty.model_outputs_ready
    assert empty.model_outputs == []
    assert {:ok, []} = NER.analyze("Zoë", nlp_artifacts: empty)
    assert {:ok, [hit]} = NER.analyze(text, nlp_artifacts: single)
    assert hit.text == "Alice"
    assert hit.byte_start == byte_size("Zoë met ")
    assert hit.byte_end == byte_size(text)
  end

  test "overlapping windows restore absolute byte offsets and keep distinct occurrences" do
    opts = [
      serving: serving(),
      model_chunking: :character,
      model_chunk_size: 16,
      model_chunk_overlap: 10,
      strict_phrase_validation: true
    ]

    text = "Zoë hi Alice near Paris today Alice"
    assert {:ok, [first, last]} = NER.analyze(text, opts)
    assert {:ok, [[], [^first, ^last]]} = NER.analyze_many(["Paris", text], opts)
    assert first.text == "Alice"
    assert first.byte_start == byte_size("Zoë hi ")
    assert last.text == "Alice"
    assert last.byte_end == byte_size(text)
  end

  test "a mismatched phrase in a later document fails the batch without partial results" do
    opts = [serving: serving("Carol"), strict_phrase_validation: true]
    texts = ["Paris", "Zoë met Alice"]
    assert {:error, :bumblebee_phrase_mismatch} = Bumblebee.build_many(texts, opts)
    assert {:error, :bumblebee_phrase_mismatch} = NER.analyze_many(texts, opts)
  end
end
