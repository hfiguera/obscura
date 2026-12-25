defmodule Obscura.Language.BatchDetectionTest do
  use ExUnit.Case, async: true

  alias Obscura.Analyzer.Result
  alias Obscura.NLP.Artifacts

  defmodule Detector do
    @behaviour Obscura.Language.Detector

    @impl true
    def detect(text, _opts) do
      send(self(), {:detected, text})

      case text do
        "hola" -> {:ok, "es"}
        "adiós" -> {:ok, :es}
        "bonjour" -> {:ok, :fr}
        "unknown" -> {:ok, :unknown}
        "unsupported" -> {:ok, "zz"}
        "error" -> {:error, {:private_failure, text}}
        _text -> {:ok, :en}
      end
    end
  end

  defmodule Recognizer do
    @behaviour Obscura.Recognizer

    @impl true
    def name, do: :language_probe

    @impl true
    def supported_entities, do: [:language_probe]

    @impl true
    def analyze(text, opts) do
      [
        %Result{
          entity: :language_probe,
          start: 0,
          end: byte_size(text),
          byte_start: 0,
          byte_end: byte_size(text),
          score: 1.0,
          recognizer: :language_probe,
          metadata: %{language: Keyword.fetch!(opts, :language)}
        }
      ]
    end

    @impl true
    def analyze_many(texts, opts) do
      send(self(), {:recognized_batch, texts, Keyword.fetch!(opts, :language)})
      Enum.map(texts, &analyze(&1, opts))
    end
  end

  defmodule ArtifactRecognizer do
    @behaviour Obscura.Recognizer

    @impl true
    def name, do: :artifact_language_probe

    @impl true
    def supported_entities, do: [:language_probe]

    @impl true
    def analyze(text, opts) do
      [result] = Recognizer.analyze(text, opts)
      artifacts = Keyword.fetch!(opts, :nlp_artifacts)
      [%{result | metadata: Map.put(result.metadata, :tokens, artifacts.tokens)}]
    end
  end

  defmodule LanguageEngine do
    @behaviour Obscura.NLP.Engine

    @impl true
    def build_artifacts(text, opts) do
      send(self(), {:nlp_language, text, Keyword.fetch!(opts, :language)})
      {:ok, Artifacts.build(text)}
    end

    @impl true
    def build_many(texts, opts) do
      send(self(), {:nlp_batch_language, texts, Keyword.fetch!(opts, :language)})

      {:ok,
       Enum.map(texts, fn text ->
         {:ok, artifacts} = build_artifacts(text, opts)
         artifacts
       end)}
    end
  end

  test "batch detection matches individual calls and preserves mixed-language input order" do
    texts = ["hola", "bonjour", "adiós", "unknown", "hola"]

    expected =
      Enum.map(texts, fn text ->
        assert {:ok, results} = Obscura.analyze(text, opts())
        assert_receive {:detected, ^text}
        results
      end)

    assert {:ok, ^expected} = Obscura.analyze_many(texts, opts())

    for text <- texts, do: assert_receive({:detected, ^text})
    refute_receive {:detected, _text}
    assert_receive {:recognized_batch, ["hola", "adiós", "hola"], :es}
    assert_receive {:recognized_batch, ["bonjour"], :fr}
    assert_receive {:recognized_batch, ["unknown"], :unknown}
  end

  test "detected languages reach NLP engines and recognizers without batch callbacks" do
    assert {:ok, [[spanish], [french], [spanish_again]]} =
             Obscura.analyze_many(
               ["hola", "bonjour", "adiós"],
               opts(recognizers: [ArtifactRecognizer], nlp_engine: LanguageEngine)
             )

    assert spanish.metadata == %{language: :es, tokens: ["hola"]}
    assert french.metadata == %{language: :fr, tokens: ["bonjour"]}
    assert spanish_again.metadata == %{language: :es, tokens: ["adiós"]}
    assert_receive {:nlp_language, "hola", :es}
    assert_receive {:nlp_language, "bonjour", :fr}
    assert_receive {:nlp_language, "adiós", :es}
    assert_receive {:nlp_batch_language, ["hola", "adiós"], :es}
    assert_receive {:nlp_batch_language, ["bonjour"], :fr}
  end

  test "precomputed artifacts stay paired with their texts when languages are grouped" do
    texts = ["hola", "bonjour", "adiós"]

    artifacts =
      Enum.map(texts, fn text ->
        %{Artifacts.build(text) | tokens: ["provided-" <> text]}
      end)

    assert {:ok, results} =
             Obscura.analyze_many(
               texts,
               opts(recognizers: [ArtifactRecognizer], nlp_artifacts: artifacts)
             )

    assert Enum.map(results, fn [result] -> result.metadata.tokens end) ==
             [["provided-hola"], ["provided-bonjour"], ["provided-adiós"]]
  end

  test "invalid artifact collections are rejected before regrouping" do
    for artifacts <- [[], [Artifacts.build("hola"), :invalid]] do
      assert {:error, :invalid_nlp_artifacts} =
               Obscura.analyze_many(["hola", "bonjour"], opts(nlp_artifacts: artifacts))
    end
  end

  test "detector errors and unsupported languages fail the batch without partial recognition" do
    for {text, reason} <- [
          {"error", {:language_detection_failed, :callback_error}},
          {"unsupported", :unsupported_language}
        ] do
      assert {:error, ^reason} = Obscura.analyze_many(["hola", text], opts())
      refute_receive {:recognized_batch, _texts, _language}
    end
  end

  test "batch detection requires a detector just like individual analysis" do
    assert {:error, :missing_language_detector} =
             Obscura.analyze_many(["hola"], opts(language_detector: nil))
  end

  test "explicit language and batching are preserved when detection is disabled" do
    assert {:ok, [[first], [second]]} =
             Obscura.analyze_many(
               ["hola", "bonjour"],
               opts(detect_language: false, language: :de)
             )

    assert first.metadata.language == :de
    assert second.metadata.language == :de
    assert_receive {:recognized_batch, ["hola", "bonjour"], :de}
    refute_receive {:detected, _text}
  end

  test "empty batches do not invoke the detector" do
    assert {:ok, []} = Obscura.analyze_many([], opts())
    refute_receive {:detected, _text}
    refute_receive {:recognized_batch, _texts, _language}
  end

  defp opts(overrides \\ []) do
    Keyword.merge(
      [
        entities: [:language_probe],
        built_ins: false,
        recognizers: [Recognizer],
        detect_language: true,
        language_detector: Detector
      ],
      overrides
    )
  end
end
