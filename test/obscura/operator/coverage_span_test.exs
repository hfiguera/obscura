defmodule Obscura.Anonymizer.CoverageSpanTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Analyzer.Result
  alias Obscura.Internal.CoverageSpan
  alias Obscura.Vault

  defmodule Fields do
    @behaviour Obscura.Recognizer
    @impl true
    def name, do: :test_fields
    @impl true
    def supported_entities, do: [:field, :peer]
    @impl true
    def analyze(_, opts), do: opts[:detections]
  end

  defmodule Probe do
    @behaviour Obscura.Operator.Custom
    @impl true
    def apply(value, context, opts) do
      send(opts.pid, {:read, context.entity, value})
      {:ok, "[READ]"}
    end
  end

  defp detection(a, b, coverage, entity \\ :field) do
    %Result{
      entity: entity,
      start: a,
      end: b,
      byte_start: a,
      byte_end: b,
      text: nil,
      recognizer: :test_fields,
      score: 0.8,
      coverage: coverage
    }
  end

  defp opts(detections) do
    [entities: [:field, :peer], built_ins: false, recognizers: [{Fields, detections: detections}]]
  end

  defp probe, do: %{type: :custom, module: Probe, options: %{pid: self()}}

  test "coverage is independent of the winning entity and cannot create a reader" do
    text = "abc-secret"
    shorter = detection(0, 1, [CoverageSpan.new(4, 10)])
    winner = detection(0, 3, [], :peer)
    opts = [conflict_strategy: :prefer_longer] ++ opts([shorter, winner])
    assert {:ok, %{text: "[REDACTED]-[REDACTED]"}} = Obscura.redact(text, opts)
    assert {:ok, %{data: %{note: "[REDACTED]-[REDACTED]"}}} = Obscura.redact(%{note: text}, opts)
    assert {:ok, [detected]} = Obscura.analyze(text, opts)
    assert detected.entity == :peer
    assert {:ok, %{text: "[REDACTED]-[REDACTED]"}} = Obscura.anonymize(text, [detected])

    assert {:ok, v} = Vault.Memory.start_link()

    for fallback <- [probe(), %{type: :pseudonymize, vault: v}, %{type: :mask, keep_last: 6}] do
      ops = %{field: %{type: :replace}, default: fallback, redacted: probe()}

      assert {:ok, %{text: "[REDACTED]bc-[REDACTED]"}} =
               Obscura.redact(text, [operators: ops] ++ opts([shorter]))

      refute_received {:read, _, _}
      assert {:ok, %{size: 0}} = Vault.info(v)
    end
  end

  test "accepted requests survive single and batch analysis and plain maps remain literal" do
    parent = %{detection(0, 1, [CoverageSpan.new(2, 4)]) | text: "x"}
    text = "x ç"
    options = opts([parent])
    assert {:ok, [result]} = Obscura.analyze(text, options)
    assert result.coverage == parent.coverage
    assert {:ok, [[^result]]} = Obscura.analyze_many([text], options)
    assert {:ok, %{text: "[REDACTED] [REDACTED]"}} = Obscura.anonymize(text, [result])
    assert {:ok, %{text: "[REDACTED] ç"}} = Obscura.anonymize(text, [Map.from_struct(parent)])

    for filter <- [[allow_list: [%{values: ["x"]}]], [score_threshold: 0.9], [entities: [:peer]]] do
      assert {:ok, %{text: ^text}} = Obscura.redact(text, Keyword.merge(options, filter))
    end
  end

  test "reject malformed ranges, split UTF-8 and forged operators before any callback" do
    for bad <- [
          nil,
          [%{byte_start: 1, byte_end: 3}],
          [CoverageSpan.new(2, 3)],
          [CoverageSpan.new(1, 2)],
          [CoverageSpan.new(1, 4)],
          [CoverageSpan.new(1, 1)],
          [Map.put(CoverageSpan.new(1, 3), :coverage_operator, probe())]
        ] do
      assert {:error, {:recognizer_failed, :test_fields, :invalid_callback_result}} =
               Obscura.redact(
                 "xé",
                 [operators: %{default: probe()}] ++ opts([detection(0, 1, bad)])
               )

      assert {:error, {:invalid_span, :invalid_coverage}} =
               Obscura.anonymize("xé", [detection(0, 1, bad)], operators: %{default: probe()})

      refute_received {:read, _, _}
    end
  end

  test "whitespace merging cannot turn a coverage request into callback input" do
    detections = [detection(0, 1, [CoverageSpan.new(1, 3)]), detection(3, 4, [])]

    for policy <- [:none, :prefer_longer, :prefer_higher_confidence, :aggressive] do
      options =
        [conflict_strategy: policy, operators: %{default: probe()}, merge_whitespace: true] ++
          opts(detections)

      assert {:ok, %{text: "[READ][REDACTED][READ]"}} = Obscura.redact("a  b", options)
      assert_received {:read, :field, "a"}
      assert_received {:read, :field, "b"}
      refute_received {:read, _, _}
    end
  end

  property "adding a detection cannot uncover an accepted byte under any conflict policy" do
    range =
      gen all(
            a <- integer(0..19),
            b <- integer((a + 1)..20),
            entity <- member_of([:field, :peer])
          ) do
        detection(a, b, [], entity)
      end

    check all(
            selected <- list_of(range, min_length: 1, max_length: 8),
            extra <- range,
            policy <-
              member_of([
                :prefer_longer,
                :aggressive,
                :prefer_higher_confidence,
                :presidio_like,
                :none
              ])
          ) do
      text = "abcdefghijklmnopqrst"
      accepted = [%{extra | score: 0.98} | selected]
      options = [conflict_strategy: policy] ++ opts(accepted)
      assert {:ok, direct} = Obscura.redact(text, options)
      assert {:ok, spans} = Obscura.analyze(text, options)
      assert {:ok, [batch]} = Obscura.analyze_many([text], options)
      assert {:ok, staged} = Obscura.anonymize(text, spans)
      assert {:ok, batched} = Obscura.anonymize(text, batch)
      assert {:ok, supplied} = Obscura.anonymize(text, accepted, conflict_strategy: policy)

      expected =
        for span <- accepted, i <- span.byte_start..(span.byte_end - 1), into: MapSet.new(), do: i

      for result <- [direct, staged, batched, supplied] do
        actual =
          for item <- result.items, i <- item.source_byte_start..(item.source_byte_end - 1), do: i

        assert actual == Enum.sort(expected)
      end
    end
  end

  property "an explicit winner never gives its reader the discarded tail" do
    check all(
            start <- integer(1..6),
            tail <- integer(1..4),
            policy <- member_of([:prefer_longer, :prefer_higher_confidence, :aggressive])
          ) do
      text = "abcdefghijkl"
      winner = %{detection(0, 8, []) | score: 0.99}
      loser = detection(max(start, tail + 1), 8 + tail, [], :peer)
      options = [conflict_strategy: policy] ++ opts([loser, winner])
      assert {:ok, [span]} = Obscura.analyze(text, options)
      assert {:ok, result} = Obscura.anonymize(text, [span], operators: %{default: probe()})
      assert_received {:read, :field, "abcdefgh"}
      refute_received {:read, _, _}
      assert result.text == "[READ][REDACTED]" <> binary_part(text, 8 + tail, 4 - tail)
    end
  end

  property "overlapping, duplicate and unsorted requests fill exactly the unowned bytes once" do
    text = "abcdefghijklmnopqrstuv"
    range = gen(all(a <- integer(0..21), b <- integer((a + 1)..22)), do: CoverageSpan.new(a, b))

    check all(
            ranges <- list_of(range, max_length: 18),
            owner <- range,
            policy <- member_of([:none, :prefer_longer, :prefer_higher_confidence, :aggressive])
          ) do
      parent = detection(owner.byte_start, owner.byte_end, ranges ++ Enum.reverse(ranges))
      options = [conflict_strategy: policy, operators: %{default: probe()}] ++ opts([parent])
      assert {:ok, result} = Obscura.redact(text, options)
      expected = binary_part(text, owner.byte_start, owner.byte_end - owner.byte_start)
      assert_received {:read, :field, ^expected}
      refute_received {:read, _, _}

      for i <- 0..21 do
        ops =
          for item <- result.items,
              item.source_byte_start <= i and i < item.source_byte_end,
              do: item.operator

        cond do
          owner.byte_start <= i and i < owner.byte_end -> assert ops == [:custom]
          Enum.any?(ranges, &(&1.byte_start <= i and i < &1.byte_end)) -> assert ops == [:replace]
          true -> assert ops == []
        end
      end
    end
  end
end
