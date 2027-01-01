defmodule Obscura.ContextTest do
  use ExUnit.Case, async: true

  use ExUnitProperties

  alias Obscura.Context.Window
  alias Obscura.NLP.Artifacts
  alias Obscura.Recognizer.PatternDefinition

  property "indexed context windows match independent prefix and suffix scans" do
    check all(
            tokens <-
              list_of(member_of(["élève", "1234", "_", "カード", "SSN", "São", "D'Angelo", "😊"]),
                max_length: 64
              ),
            left <- integer(0..10),
            right <- integer(0..10),
            text = Enum.join(tokens, " - "),
            first <- integer(0..byte_size(text)),
            last <- integer(first..byte_size(text))
          ) do
      artifacts = Artifacts.build(text)
      terms = Enum.zip(artifacts.token_offsets, artifacts.normalized_tokens)
      before = for {pos, word} <- terms, pos.byte_end <= first, do: word
      following = for {pos, word} <- terms, pos.byte_start >= last, do: word
      expected = [Enum.take(before, -left), Enum.take(following, right)]
      assert Window.groups(Window.index(artifacts), first, last, left, right) == expected
    end
  end

  test "context boosts scores and records explanation metadata" do
    {:ok, [without_context]} =
      Obscura.analyze("Value 202-555-0188", entities: [:phone], explain: true)

    {:ok, [with_context]} =
      Obscura.analyze("Phone 202-555-0188",
        entities: [:phone],
        profile: :context,
        context: ["phone"],
        explain: true
      )

    assert with_context.score > without_context.score
    assert with_context.score <= 1.0
    assert "phone" in with_context.explanation.context_words
    assert with_context.explanation.score_context_delta > 0.0
  end

  test "whole-word context does not boost substring-only matches" do
    {:ok, [without_context]} =
      Obscura.analyze("Value 202-555-0188",
        entities: [:phone],
        profile: :context,
        context: ["one"],
        explain: true
      )

    {:ok, [with_context]} =
      Obscura.analyze("Phone 202-555-0188",
        entities: [:phone],
        profile: :context,
        context: ["phone"],
        explain: true
      )

    assert without_context.explanation.context_words == []
    assert with_context.score > without_context.score
  end

  test "context policies can reject weak spans unless supportive context appears" do
    policy = %{
      phone: %{
        context_words: ["phone"],
        require_context_below: 0.95,
        min_score: 0.95
      }
    }

    assert {:ok, []} =
             Obscura.analyze("Value 202-555-0188",
               entities: [:phone],
               profile: :context,
               context_policies: policy
             )

    assert {:ok, [phone]} =
             Obscura.analyze("Phone 202-555-0188",
               entities: [:phone],
               profile: :context,
               context_policies: policy
             )

    assert phone.score == 0.95
    assert phone.metadata.context_policy == :require_context_below
    assert phone.metadata.supportive_context_word == "phone"
  end

  test "a recognizer and entity policy takes precedence and lowers weak scores before filtering" do
    policies = %{
      :context_probe => %{reject_below: 0.9},
      {:context_probe, :context_probe} => %{lower_below: 0.6, low_score_multiplier: 0.5}
    }

    assert {:ok, [result]} = probe("X1", context_policies: policies, score_threshold: 0.25)
    assert result.score == 0.25
    assert result.metadata.context_policy == :lower_below
    assert result.metadata.context_policy_score_delta == -0.25
    assert {:ok, []} = probe("X1", context_policies: policies, score_threshold: 0.26)
  end

  test "reject_below accepts a score at the boundary and requires context below it" do
    policy = %{context_probe: %{reject_below: 0.6, context_words: ["badge"]}}
    assert {:ok, []} = probe("ticket X1", context_policies: policy)
    assert {:ok, [result]} = probe("badge X1", context_policies: policy)
    assert result.metadata.context_matched
    assert result.metadata.context_policy == :reject_below

    boundary = %{context_probe: %{reject_below: 0.5}}
    assert {:ok, [%{score: 0.5}]} = probe("ticket X1", context_policies: boundary)
  end

  test "whole-word context never falls back to substring matches" do
    assert {:ok, [result]} = probe("phone X1", context: ["one"])

    assert result.score == 0.5
    refute Map.get(result.metadata, :context_matched, false)
  end

  test "substring context remains explicitly available" do
    assert {:ok, [result]} =
             probe("phone X1", context: ["one"], context_match: :substring)

    assert result.score > 0.5
    assert result.metadata.context_matched
  end

  test "whole-word context respects token limits and excludes the candidate itself" do
    for {text, opts} <- [
          {"phone X1", [context: ["phone"], context_prefix_count: 0]},
          {"X1 phone", [context: ["phone"], context_suffix_count: 0]},
          {"X1", [context: ["X1"]]}
        ] do
      assert {:ok, [result]} = probe(text, opts)
      assert result.score == 0.5
      refute Map.get(result.metadata, :context_matched, false)
    end
  end

  test "context phrases cannot cross the candidate or skip or reorder tokens" do
    for text <- ["gift X1 card", "card gift X1", "gift prepaid card X1"] do
      assert {:ok, [result]} = probe(text, context: ["gift card"])
      assert result.score == 0.5
      refute Map.get(result.metadata, :context_matched, false)
    end
  end

  test "contiguous context phrases match on either side with normalized Unicode tokens" do
    for text <- ["GIFT CARD X1", "X1 gift card", "CARTÃO PRESENTE X1", "X1 cartão presente"] do
      assert {:ok, [result]} = probe(text, context: ["gift card", "cartão presente"])
      assert result.score > 0.5
      assert result.metadata.context_matched
    end
  end

  test "substring matches cannot satisfy required context or trigger negative rejection" do
    assert {:ok, []} =
             probe("phone X1",
               context: ["one"],
               probe_metadata: %{requires_context: true}
             )

    for text <- ["phone X1", "gift X1 card"] do
      assert {:ok, [result]} =
               probe(text,
                 probe_metadata: %{
                   negative_context_words: ["one", "gift card"],
                   negative_context_reject: true
                 }
               )

      refute Map.get(result.metadata, :negative_context_matched, false)
    end
  end

  defp probe(text, opts) do
    {metadata, opts} = Keyword.pop(opts, :probe_metadata, %{})

    recognizer =
      PatternDefinition.new!(
        name: :context_probe,
        entity: :context_probe,
        patterns: [%{name: :candidate, regex: ~r/X1/, score: 0.5}],
        metadata: metadata
      )

    Obscura.analyze(
      text,
      Keyword.merge(
        [
          profile: :context,
          entities: [:context_probe],
          built_ins: false,
          recognizers: [recognizer]
        ],
        opts
      )
    )
  end
end
