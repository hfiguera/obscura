defmodule Obscura.Recognizer.NER.RealModelTest do
  use ExUnit.Case, async: false

  alias Obscura.Eval.ModelSuites
  alias Obscura.Eval.Operational.ResourceSampler
  alias Obscura.Recognizer.NER
  alias Obscura.Recognizer.NER.EMLXQueues
  alias Obscura.Recognizer.NER.Serving
  alias Obscura.Vault.Memory

  @compile {:no_warn_undefined, EMLX}

  @moduletag :real_model
  @moduletag timeout: 300_000

  test "dslim bert base NER runs through Obscura analyze, redaction, and vault flow" do
    text = "Rachel works at Google in Paris."

    assert {:ok, serving} =
             Serving.build(
               model: :dslim_bert_base_ner,
               compile: [batch_size: 1, sequence_length: 32],
               real_model_backend: ModelSuites.ner_backend!(System.get_env()),
               offline: true
             )

    if serving.backend == :emlx, do: check_cold_queues(serving, text)

    opts = [
      entities: [:person, :organization, :location],
      built_ins: false,
      recognizers: [{NER, serving: serving, label_map: serving.model_spec.label_map}],
      recognizer_timeout: 60_000
    ]

    assert {:ok, results} = Obscura.analyze(text, opts)

    assert Enum.map(results, &{&1.entity, &1.text}) == [
             {:person, "Rachel"},
             {:organization, "Google"},
             {:location, "Paris"}
           ]

    replace = [operators: %{default: %{type: :replace, value: "[REDACTED]"}}] ++ opts
    expected = "[REDACTED] works at [REDACTED] in [REDACTED]."
    assert {:ok, %{text: ^expected}} = Obscura.redact(text, replace)
    assert {:ok, %{data: %{message: ^expected}}} = Obscura.redact(%{message: text}, replace)

    assert {:ok, vault} = Memory.start_link()
    reversible = [operators: %{default: %{type: :pseudonymize}}, vault: vault] ++ opts
    assert {:ok, pseudonymized} = Obscura.redact(text, reversible)
    refute String.contains?(pseudonymized.text, ["Rachel", "Google", "Paris"])
    assert {:ok, ^text} = Obscura.rehydrate(pseudonymized.text, vault: vault)

    assert {:ok, [%{content: safe_content}], llm_vault} =
             Obscura.LLM.redact_messages(
               [%{role: "user", content: text}],
               [create_vault: true] ++ opts
             )

    refute String.contains?(safe_content, ["Rachel", "Google", "Paris"])
    assert {:ok, ^text} = Obscura.LLM.rehydrate_response(safe_content, vault: llm_vault)
  end

  defp check_cold_queues(serving, text) do
    assert %{gpu_memory: %{active: active, cache: cache, peak: peak}} =
             ResourceSampler.capture(gpu: true)

    assert active > 0 and peak >= active and cache >= 0

    assert {:ok, resources} = EMLXQueues.attach(%{primary: serving, location: serving}, 2)
    assert resources.primary.emlx_pool == resources.location.emlx_pool
    assert resources.primary.backend_metadata.emlx_queues == 2
    pool = resources.primary.emlx_pool
    {_, {first, second}} = pool
    refute first.ref == second.ref

    opts = [
      entities: [:person, :organization, :location],
      built_ins: false,
      recognizers: [{NER, serving: resources.primary, label_map: serving.model_spec.label_map}]
    ]

    tasks = for _ <- 1..4, do: Task.async(fn -> Obscura.analyze(text, opts) end)
    assert [{:ok, results}] = tasks |> Task.await_many(60_000) |> Enum.uniq()
    assert Enum.map(results, & &1.text) == ["Rachel", "Google", "Paris"]

    original = EMLX.resolve_worker(:gpu)
    assert {first.ref, :gpu} == EMLXQueues.run(pool, fn -> EMLX.resolve_worker(:gpu) end)
    assert {second.ref, :gpu} == EMLXQueues.run(pool, fn -> EMLX.resolve_worker(:gpu) end)
    assert_raise RuntimeError, fn -> EMLXQueues.run(pool, fn -> raise "interrupted" end) end
    assert EMLX.resolve_worker(:gpu) == original
  end
end
