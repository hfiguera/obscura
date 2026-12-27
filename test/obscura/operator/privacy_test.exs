defmodule Obscura.Anonymizer.PrivacyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Operator.Hash
  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defmodule Probe do
    @behaviour Obscura.Operator.Custom
    @impl true
    def apply(value, context, opts) do
      send(opts.pid, {:seen, context.entity, value})
      {:ok, "[PRIVATE]"}
    end
  end

  # Each source character identifies its exact position, and none occur
  # in tokens, digests or placeholders. The oracle needs no resolver code.
  @chars Enum.map(0..23, &<<0x4E00 + &1::utf8>>)
  @text Enum.join(@chars)
  @policies [
    [],
    [conflict_strategy: :prefer_longer],
    [conflict_strategy: :aggressive],
    [conflict_strategy: :prefer_higher_confidence],
    [conflict_strategy: :none],
    [conflict_strategy: :presidio_like]
  ]

  defp span({entity, a, b}), do: %{entity: entity, byte_start: a * 3, byte_end: b * 3}

  defp ranges(entities) do
    gen all(entity <- member_of(entities), a <- integer(0..23), b <- integer((a + 1)..24)) do
      {entity, a, b}
    end
  end

  defp probe, do: %{type: :custom, module: Probe, options: %{pid: self()}}

  property "ordered disjoint inputs and the general overlap planner enforce the same operators" do
    check all(n <- integer(2..8), keep <- integer(0..3), policy <- member_of(@policies)) do
      spans =
        for i <- 0..(n - 1),
            do: span({if(rem(i, 2) == 0, do: :person, else: :phone), i * 3, (i + 1) * 3})

      ops = %{default: %{type: :mask, keep_last: keep}, phone: %{type: :redact}}
      opts = [operators: ops] ++ policy
      assert {:ok, result} = Obscura.anonymize(@text, spans, opts)
      assert {:ok, ^result} = Obscura.anonymize(@text, Enum.reverse(spans), opts)
    end
  end

  test "a disjoint partial field cannot disclose a mask suffix or reach a callback" do
    field = Map.put(span({:person, 0, 3}), :metadata, %{partial_field: true})

    for op <- [probe(), %{type: :mask, keep_last: 2}] do
      assert {:ok, result} = Obscura.anonymize(@text, [field], operators: %{default: op})
      refute String.contains?(result.text, Enum.take(@chars, 3))
      refute_received {:seen, _, _}
    end
  end

  @winner_policies [:prefer_longer, :prefer_higher_confidence, :aggressive]

  test "deleting the title cannot expose the first name when a crossing organization wins" do
    spans =
      for {entity, first, last} <- [
            {:person, 0, 14},
            {:title, 0, 3},
            {:organization, 9, 21},
            {:location, 15, 21}
          ],
          do: %{entity: entity, byte_start: first, byte_end: last}

    for policy <- @winner_policies,
        type <- [:replace, :mask],
        order <- [spans, Enum.reverse(spans)] do
      ops = %{title: %{type: :redact}, default: %{type: type}}

      assert {:ok, result} =
               Obscura.anonymize("Dr. Jane Smith London", order,
                 operators: ops,
                 conflict_strategy: policy
               )

      refute result.text =~ ~r/Jane|Smith|London/
      assert [%{operator: :redact, source_byte_end: 3} | _] = result.items
    end
  end

  property "privacy cuts cannot uncover bytes originally selected by a winner policy" do
    check all(
            policy <- member_of(@winner_policies),
            type <- member_of([:replace, :mask, :hash]),
            input <-
              list_of(ranges([:person, :location, :organization]), min_length: 1, max_length: 12),
            cuts <- list_of(ranges([:erased]), min_length: 1, max_length: 5),
            reverse <- boolean(),
            max_runs: 300
          ) do
      spans = Enum.map(input ++ cuts, &span/1)
      order = if reverse, do: Enum.reverse(spans), else: spans
      ops = %{default: %{type: type}, erased: %{type: :redact}}

      assert {:ok, result} =
               Obscura.anonymize(@text, order, operators: ops, conflict_strategy: policy)

      original = Obscura.Conflict.resolve(order, policy)

      for s <- original ++ Enum.map(cuts, &span/1),
          char <- String.codepoints(slice(s.byte_start, s.byte_end)) do
        refute result.text =~ char
      end
    end
  end

  setup do
    {:ok, vault} = Memory.start_link()
    {:ok, vault: vault}
  end

  property "every source byte is covered exactly once and only authorized suffixes survive", %{
    vault: vault
  } do
    operators = %{
      erased: %{type: :redact},
      private: %{type: :replace},
      digest: %{type: :hash},
      hidden: %{type: :mask},
      short: %{type: :mask, keep_last: 2},
      long: %{type: :mask, keep_last: 5},
      token: %{type: :pseudonymize},
      callback: probe()
    }

    check all(input <- list_of(ranges(Map.keys(operators)), max_length: 16), max_runs: 250) do
      :ok = Vault.clear(vault)
      spans = Enum.map(input, &span/1)
      opts = [operators: operators, vault: vault]
      assert {:ok, result} = Obscura.anonymize(@text, spans, opts)
      expected = for {_, a, b} <- input, i <- a..(b - 1), into: MapSet.new(), do: i

      actual =
        for item <- result.items,
            i <- div(item.source_byte_start, 3)..(div(item.source_byte_end, 3) - 1),
            do: i

      assert actual == Enum.sort(expected)

      for i <- expected do
        active = Enum.filter(input, fn {_, a, b} -> a <= i and i < b end)
        assert_visibility(active, i, result.text)
      end

      assert_sinks(result, spans, vault)
    end
  end

  defp assert_visibility(active, i, output) do
    if String.contains?(output, Enum.at(@chars, i)) do
      for {entity, _, last} <- active do
        assert entity in [:short, :long]
        assert last - i <= Map.fetch!(%{short: 2, long: 5}, entity)
      end
    end
  end

  defp assert_sinks(result, spans, vault) do
    protected = Enum.filter(spans, &(&1.entity in [:erased, :private, :hidden, :digest]))
    assert {:ok, restored} = Obscura.rehydrate(result.text, vault: vault)

    for span <- protected, char <- String.codepoints(slice(span.byte_start, span.byte_end)) do
      refute restored =~ char
    end

    for span <- spans, span.entity in [:short, :long] do
      refute Enum.any?(result.items, fn item ->
               item.operator == :custom and item.source_byte_start < span.byte_end and
                 span.byte_start < item.source_byte_end
             end)
    end

    Enum.each(result.items, &assert_item(&1, protected, spans, vault))

    refute_received {:seen, _, _}
    assert {:ok, %{size: size}} = Vault.info(vault)
    assert size == Enum.count(result.items, &(&1.operator == :pseudonymize))
  end

  defp assert_item(item, protected, spans, vault) do
    first = item.source_byte_start
    last = item.source_byte_end
    value = slice(first, last)

    if item.operator in [:custom, :hash] do
      assert Enum.any?(
               spans,
               &(&1.entity == item.entity and &1.byte_start == first and &1.byte_end == last)
             )
    end

    if item.operator in [:custom, :pseudonymize] do
      refute Enum.any?(protected, &(&1.byte_start < last and first < &1.byte_end))
    end

    assert_replacement(item, value, vault)
  end

  defp assert_replacement(item, value, vault) do
    case item.operator do
      :custom ->
        assert_received {:seen, :callback, ^value}

      :pseudonymize ->
        assert {:ok, %{value: ^value}} = Vault.lookup_token(vault, item.replacement)

      :hash ->
        assert Hash.verify(value, item.replacement)

      _ ->
        :ok
    end
  end

  defp slice(a, b), do: binary_part(@text, a, b - a)

  test "an intermediate vault never gives a callback access to a masked value", %{vault: vault} do
    spans = Enum.map([{:note, 0, 20}, {:token, 1, 19}, {:callback, 3, 18}], &span/1)

    operators = %{
      note: %{type: :mask, keep_last: 4},
      token: %{type: :pseudonymize},
      callback: probe()
    }

    assert {:ok, result} = Obscura.anonymize(@text, spans, operators: operators, vault: vault)
    refute_received {:seen, _, _}
    assert {:ok, restored} = Obscura.rehydrate(result.text, vault: vault)
    for char <- Enum.slice(@chars, 3, 15), do: refute(restored =~ char)
  end

  property "ambiguous readers fail before any callback or vault write", %{vault: vault} do
    assert {:ok, second} = Memory.start_link()
    token = %{type: :pseudonymize, vault: vault}
    other = %{type: :pseudonymize, vault: second}
    callback = probe()
    alternate = put_in(callback, [:options, :role], :alternate)

    check all(
            offset <- integer(0..6),
            policy <- member_of(@policies),
            {left, right} <- member_of([{token, other}, {callback, alternate}]),
            reverse <- boolean()
          ) do
      opts = [operators: %{first: token, next: callback, left: left, right: right}] ++ policy

      spans =
        Enum.map(
          [{:first, 0, 2}, {:next, 2, 4}, {:left, 5, 14}, {:right, 5 + offset, 14 + offset}],
          &span/1
        )

      input = if reverse, do: Enum.reverse(spans), else: spans

      assert {:error, %{reason: :overlapping_spans}} = Obscura.anonymize(@text, input, opts)
      assert {:ok, %{size: 0}} = Vault.info(vault)
      assert {:ok, %{size: 0}} = Vault.info(second)
      refute_received {:seen, _, _}
    end
  end

  property "deleted bytes never reach a vault under any conflict strategy or input order", %{
    vault: vault
  } do
    operators = %{default: %{type: :pseudonymize}, erased: %{type: :redact}}

    check all(
            cuts <- list_of(ranges([:erased]), min_length: 1, max_length: 10),
            policy <- member_of(@policies)
          ) do
      spans = Enum.map([{:person, 0, 24} | cuts], &span/1)
      hidden = for {_, a, b} <- cuts, i <- a..(b - 1), into: MapSet.new(), do: i

      expected =
        for {char, i} <- Enum.with_index(@chars),
            not MapSet.member?(hidden, i),
            into: "",
            do: char

      for order <- [spans, Enum.reverse(spans)] do
        :ok = Vault.clear(vault)

        assert {:ok, result} =
                 Obscura.anonymize(@text, order, [vault: vault, operators: operators] ++ policy)

        assert {:ok, ^expected} = Obscura.rehydrate(result.text, vault: vault)
        assert_sinks(result, spans, vault)
      end
    end
  end

  property "nested vault ownership is independent of order and inherited configuration", %{
    vault: outer
  } do
    assert {:ok, inner} = Memory.start_link()

    check all(
            a <- integer(1..20),
            b <- integer((a + 1)..23),
            policy <- member_of(@policies),
            inner_key <- member_of([:secret, :default])
          ) do
      spans = [span({:note, 0, 24}), span({:secret, a, b})]

      operators = %{
        inner_key => %{type: :pseudonymize, vault: inner},
        note: %{type: :pseudonymize, vault: outer}
      }

      expected = slice(3 * a, 3 * b)

      for order <- [spans, Enum.reverse(spans)] do
        :ok = Vault.clear(outer)
        :ok = Vault.clear(inner)
        assert {:ok, result} = Obscura.anonymize(@text, order, [operators: operators] ++ policy)
        assert [_, token, _] = result.items
        assert {:ok, %{value: ^expected}} = Vault.lookup_token(inner, token.replacement)
        assert {:ok, partial} = Obscura.rehydrate(result.text, vault: outer)
        assert partial == slice(0, 3 * a) <> token.replacement <> slice(3 * b, 72)
        assert {:ok, @text} = Obscura.rehydrate(partial, vault: inner)
      end
    end
  end
end
