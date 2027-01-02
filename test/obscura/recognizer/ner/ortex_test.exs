defmodule Obscura.Recognizer.NER.OrtexTest do
  use ExUnit.Case, async: true

  alias Obscura.Recognizer.NER.Ortex

  test "exposes analyzer recognizer callbacks" do
    assert Ortex.name() == :ner_ortex

    assert Ortex.supported_entities() == [
             :credit_card,
             :date_time,
             :email,
             :id,
             :ip_address,
             :location,
             :organization,
             :password,
             :patient_id,
             :person,
             :phone,
             :street_address,
             :url,
             :us_driver_license,
             :us_ssn,
             :username,
             :zip_code
           ]
  end

  test "rejects CoreML before loading a token classifier" do
    assert {:error, %Obscura.ConfigurationError{option: :execution_providers}} =
             Ortex.build(execution_providers: [:coreml, :cpu])
  end

  test "returns clear missing Ortex dependency error" do
    assert {:error, {:missing_optional_dependency, :ortex}} =
             Ortex.build(dependency_checker: fn _module -> false end)
  end

  test "returns clear missing Tokenizers dependency error" do
    assert {:error, {:missing_optional_dependency, :tokenizers}} =
             Ortex.build(dependency_checker: fn module -> module == :"Elixir.Ortex" end)
  end

  test "requires a local model directory" do
    checker = fn
      :"Elixir.Ortex" -> true
      :"Elixir.Tokenizers.Tokenizer" -> true
      _module -> false
    end

    assert {:error, :missing_ner_ortex_model_dir} =
             Ortex.build(dependency_checker: checker)
  end

  test "analyzer callback requires an explicit serving" do
    assert {:error, :missing_ner_ortex_serving} = Ortex.analyze("Alice", [])
    assert {:error, :invalid_ner_ortex_serving} = Ortex.analyze("Alice", serving: :bad)
  end

  test "trimming a multi-token name keeps UTF-8 boundaries and separates the next person" do
    text = "(José Silva), Ana"

    tokens = [
      %{label: "B-PER", score: 0.9, start: 0, end: 6},
      %{label: "E-PER", score: 0.7, start: 7, end: 14},
      %{label: "B-PER", score: 0.95, start: 15, end: 18}
    ]

    assert [first, second] = Ortex.debug_aggregate_tokens(tokens, text)
    assert binary_part(text, first.start, first.end - first.start) == "José Silva"
    assert first.metadata.boundary_trimmed
    assert_in_delta first.score, 0.8, 0.0001
    assert binary_part(text, second.start, second.end - second.start) == "Ana"
    refute second.metadata.boundary_trimmed
  end

  test "outside tokens break equal-label groups" do
    tokens = [
      %{label: "I-CITY", score: 0.9, start: 0, end: 5},
      %{label: "O", score: 0.99, start: 6, end: 9},
      %{label: "I-CITY", score: 0.8, start: 10, end: 15}
    ]

    assert [first, second] =
             Ortex.debug_aggregate_tokens(tokens, "Paris and Tokyo", trim_boundaries: false)

    assert %{label: "CITY", start: 0, end: 5} = first
    assert %{label: "CITY", start: 10, end: 15} = second
  end
end
