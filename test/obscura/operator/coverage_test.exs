defmodule Obscura.Anonymizer.CoverageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Internal.CoverageSpan
  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defp span(entity, first, last), do: %{entity: entity, byte_start: first, byte_end: last}

  test "crossing chains merge transitively without absorbing adjacent spans or gaps" do
    text = "éAbc東京Z!"

    spans = [
      span(:person, 4, 8),
      span(:person, 0, 3),
      span(:phone, 11, 12),
      span(:location, 2, 5),
      span(:location, 5, 11)
    ]

    assert {:ok, %{text: "[REDACTED][PHONE]!", items: [first, second]} = result} =
             Obscura.anonymize(text, spans)

    assert {first.source_byte_start, first.source_byte_end} == {0, 11}
    assert {second.replacement_byte_start, second.replacement_byte_end} == {10, 17}
    assert {:ok, ^result} = Obscura.anonymize(text, Enum.reverse(spans))
  end

  test "a containing placeholder wins over nested spans and duplicate ranges" do
    outer = span(:email, 0, 9)
    inner = span(:domain, 2, 9)

    assert {:ok, %{text: "[EMAIL]", items: [%{entity: :email}]}} =
             Obscura.anonymize("a@foo.com", [inner, outer, outer])
  end

  test "a component domain stays with the email or URL while a standalone domain is masked" do
    text = "a.ban@example.org https://example.org/ other.org"

    operators = %{
      default: %{type: :mask},
      email: %{type: :pseudonymize},
      url: %{type: :pseudonymize}
    }

    assert {:ok, spans} = Obscura.analyze(text, profile: :fast, conflict_strategy: :none)
    assert Enum.count(spans, &(&1.entity == :domain)) == 3

    for input <- [spans, Enum.reverse(spans)] do
      assert {:ok, vault} = Memory.start_link()
      opts = [operators: operators, vault: vault, conflict_strategy: :none]

      assert {:ok, %{items: [email, url, domain], text: safe}} =
               Obscura.anonymize(text, input, opts)

      assert {:ok, %{value: "a.ban@example.org"}} = Vault.lookup_token(vault, email.replacement)
      assert {:ok, %{value: "https://example.org/"}} = Vault.lookup_token(vault, url.replacement)
      assert {domain.entity, domain.operator} == {:domain, :mask}

      assert {:ok, "a.ban@example.org https://example.org/ *********"} =
               Obscura.rehydrate(safe, vault: vault)
    end
  end

  test "email pseudonymization respects explicit domain rules and independent identifiers" do
    email = %{type: :pseudonymize}

    for {address, operators, expected} <- [
          {"Alice.Smith@example.com", %{email: email, domain: %{type: :mask}},
           "***********@example.com"},
          {"Alice.Smith@example.com", %{email: email, default: %{type: :redact}}, "@example.com"},
          {"123-45-6789@example.com", %{email: email}, "[REDACTED]@example.com"}
        ] do
      assert {:ok, vault} = Memory.start_link()

      assert {:ok, result} =
               Obscura.redact(address, profile: :fast, operators: operators, vault: vault)

      assert {:ok, ^expected} = Obscura.rehydrate(result.text, vault: vault)
    end
  end

  test "placeholder collections merge unless an explicit conflict policy takes precedence" do
    spans = [span(:email, 0, 5), span(:phone, 3, 6)]
    assert {:ok, %{text: "[REDACTED]!"}} = Obscura.anonymize("abcdef!", spans)

    assert {:ok, %{text: "[EMAIL][REDACTED]!"}} =
             Obscura.anonymize("abcdef!", spans, conflict_strategy: :prefer_longer)

    operators = %{
      default: %{type: :replace, value: "private"},
      email: %{type: :replace, value: "email"}
    }

    assert {:ok, %{text: "private!"}} = Obscura.anonymize("abcdef!", spans, operators: operators)

    assert {:ok, %{text: "mixed!"}} =
             Obscura.anonymize("abcdef!", spans,
               operators: Map.put(operators, :redacted, %{type: :replace, value: "mixed"})
             )

    assert {:ok, %{text: "email[REDACTED]!"}} =
             Obscura.anonymize("abcdef!", spans,
               operators: Map.put(operators, :conflict_policy, :prefer_longer)
             )
  end

  test "a separate mask does not disable full replacement of crossing spans" do
    spans = [span(:person, 0, 5), span(:email, 3, 6), span(:phone, 7, 10)]
    operators = %{phone: %{type: :mask, keep_last: 1}}

    assert {:ok, %{text: "[REDACTED] **3"}} =
             Obscura.anonymize("abcdef 123", spans, operators: operators)
  end

  test "crossing replacements and deletions never fall back to a partial default mask" do
    spans = [span(:person, 0, 5), span(:email, 3, 6)]

    operators = %{
      default: %{type: :mask, keep_last: 1},
      person: %{type: :replace, value: "person"},
      email: %{type: :replace, value: "email"}
    }

    assert {:ok, %{text: "[REDACTED]!"}} =
             Obscura.anonymize("abcdef!", spans, operators: operators)

    assert {:ok, %{text: "!", items: [%{operator: :redact}]}} =
             Obscura.anonymize("abcdef!", spans,
               operators: %{operators | email: %{type: :redact}}
             )
  end

  test "policies that retain overlaps merge full replacements and reject ambiguous masks" do
    spans = [span(:email, 0, 5), span(:phone, 3, 6)]

    for strategy <- [false, :none, :presidio_like] do
      operators = %{conflict_policy: strategy}

      assert {:ok, %{text: "[REDACTED]!"}} =
               Obscura.anonymize("abcdef!", spans, operators: operators)

      assert {:error,
              %Obscura.Anonymizer.Error{field: :conflict_strategy, reason: :overlapping_spans}} =
               Obscura.anonymize("abcdef!", spans,
                 operators: Map.put(operators, :email, %{type: :mask})
               )
    end
  end

  test "an email mask keeps the full identifier when a longer person span crosses it" do
    text = "Elizabeth Anderson Bob.Smith@acme.co"
    spans = [span(:person, 0, 22), span(:email, 19, 36), span(:domain, 19, 28)]
    opts = [operators: %{email: %{type: :mask}}]

    for input <- [spans, Enum.reverse(spans)] do
      assert {:ok, %{text: "[REDACTED]*****************", items: [prefix, email]}} =
               Obscura.anonymize(text, input, opts)

      assert {prefix.source_byte_start, prefix.source_byte_end} == {0, 19}

      assert {email.entity, email.operator, email.source_byte_start, email.source_byte_end} ==
               {:email, :mask, 19, 36}
    end
  end

  test "overlapping and disjoint deletions are never stored in an enclosing pseudonym" do
    text = "é1234567東京890end"

    spans = [
      span(:person, 0, byte_size(text)),
      span(:email, 2, 7),
      span(:phone, 5, 9),
      span(:phone, 15, 18)
    ]

    for strategy <- [
          [],
          [conflict_strategy: :prefer_longer],
          [conflict_strategy: :none],
          [conflict_strategy: :prefer_higher_confidence],
          [conflict_strategy: :presidio_like]
        ] do
      assert {:ok, vault} = Memory.start_link()

      operators = %{
        default: %{type: :pseudonymize},
        email: %{type: :redact},
        phone: %{type: :redact}
      }

      opts = [operators: operators, vault: vault] ++ strategy
      assert {:ok, result} = Obscura.anonymize(text, Enum.reverse(spans), opts)
      assert {:ok, "é東京end"} = Obscura.rehydrate(result.text, vault: vault)
      assert {:error, {:value_not_found, :person}} = Vault.lookup_value(vault, :person, text)

      tokens = for item <- result.items, item.operator == :pseudonymize, do: item.replacement

      values =
        for token <- tokens do
          assert {:ok, entry} = Vault.lookup_token(vault, token)
          entry.value
        end

      assert values == ["é", "東京", "end"]
    end
  end

  test "a partial mask cannot expose a more strictly protected identifier" do
    spans = [span(:street_address, 0, 16), span(:us_ssn, 5, 16)]

    for input <- [spans, Enum.reverse(spans)],
        op <- [
          %{type: :hash},
          %{type: :replace, value: "[SSN]"},
          %{type: :mask},
          %{type: :mask, keep_last: 2}
        ],
        policy <- [
          [],
          [conflict_strategy: :none],
          [conflict_strategy: :prefer_higher_confidence],
          [conflict_strategy: :aggressive],
          [conflict_strategy: :presidio_like]
        ] do
      operators = %{default: %{type: :mask, keep_last: 4}, us_ssn: op}
      opts = [operators: operators] ++ policy
      assert {:ok, result} = Obscura.anonymize("Oak: 123-45-6789", input, opts)
      assert [%{replacement: "*****"}, ssn] = result.items
      assert {ssn.entity, ssn.operator} == {:us_ssn, op.type}
      if op.type != :hash, do: refute(result.text =~ "6789")
      if op[:keep_last] == 2, do: assert(ssn.replacement == "*********89")
    end
  end

  test "nested and crossing protections never put protected fragments back into the vault" do
    text = "é12345678東京"

    spans = [
      span(:person, 0, byte_size(text)),
      span(:phone, 2, 8),
      span(:us_ssn, 3, 5),
      span(:email, 6, 10)
    ]

    operators = %{
      person: %{type: :pseudonymize},
      phone: %{type: :mask},
      us_ssn: %{type: :replace},
      email: %{type: :hash}
    }

    assert {:ok, vault} = Memory.start_link()
    assert {:ok, result} = Obscura.anonymize(text, spans, operators: operators, vault: vault)

    values =
      for item <- result.items, item.operator == :pseudonymize do
        assert {:ok, entry} = Vault.lookup_token(vault, item.replacement)
        entry.value
      end

    assert values == ["é", "東京"]
  end

  test "an identical deletion beats a higher-scoring mask and a shortened mask reveals no new suffix" do
    mask = Map.put(span(:person, 0, 8), :score, 1.0)
    deletion = Map.put(span(:phone, 0, 8), :score, 0.5)
    opts = [operators: %{person: %{type: :mask, keep_last: 4}, phone: %{type: :redact}}]
    assert {:ok, %{text: "!"}} = Obscura.anonymize("abcdefgh!", [mask, deletion], opts)

    assert {:ok, %{text: "****!"}} =
             Obscura.anonymize("abcdefgh!", [mask, span(:phone, 4, 8)], opts)
  end

  test "a deletion bridging two masks removes the entire requested range" do
    spans = [span(:email, 0, 5), span(:person, 3, 10), span(:phone, 8, 11)]
    operators = %{person: %{type: :redact}, default: %{type: :mask}}

    assert {:ok, %{text: "****!", items: [_, gap, last]}} =
             Obscura.anonymize("a@b.c東123!", spans, operators: operators)

    assert {gap.operator, gap.source_byte_start, gap.source_byte_end} == {:redact, 3, 10}
    assert {last.replacement_byte_start, last.replacement_byte_end} == {3, 4}
  end

  test "whitespace merging combines gaps between crossing detections" do
    text = "alice@example.com Jane Bob bob@example.org"

    opts = [
      profile: :fast,
      entities: [:email, :person],
      deny_lists: [%{entity: :person, values: ["example.com Jane", "Bob bob"]}],
      merge_whitespace: true,
      operators: %{default: %{type: :mask}}
    ]

    assert {:ok, %{text: safe, items: [first, gap, last]}} = Obscura.redact(text, opts)
    assert safe == String.duplicate("*", 17) <> "[REDACTED]" <> String.duplicate("*", 15)
    assert {first.entity, gap.entity, last.entity} == {:email, :redacted, :email}
    assert {gap.source_byte_start, gap.source_byte_end} == {17, 27}
    assert gap.metadata.merged
  end

  test "merging adjacent vault gaps preserves their full source including whitespace" do
    spans = for {a, b} <- [{0, 6}, {4, 8}, {9, 13}, {11, 17}], do: span(:person, a, b)
    text = "abcdefgh ijklmnop"
    assert {:ok, vault} = Memory.start_link()
    opts = [operators: %{default: %{type: :pseudonymize}}, merge_whitespace: true, vault: vault]

    assert {:ok, %{items: [_, gap, _], text: safe}} = Obscura.anonymize(text, spans, opts)
    assert {:ok, %{value: "gh ij"}} = Vault.lookup_token(vault, gap.replacement)
    assert {:ok, ^text} = Obscura.rehydrate(safe, vault: vault)
  end

  test "ambiguous assignments to different vaults fail before any token is stored" do
    assert {:ok, first} = Memory.start_link()
    assert {:ok, second} = Memory.start_link()
    operators = %{person: %{type: :pseudonymize}, phone: %{type: :pseudonymize, vault: second}}

    for phone <- [span(:phone, 4, 10), span(:phone, 6, 12)] do
      spans = [span(:person, 0, 3), span(:person, 4, 10), phone]

      assert {:error, %Obscura.Anonymizer.Error{reason: :overlapping_spans}} =
               Obscura.anonymize("abc defghijk", spans,
                 operators: operators,
                 vault: first,
                 conflict_strategy: :prefer_longer
               )

      assert {:error, {:value_not_found, :person}} = Vault.lookup_value(first, :person, "abc")
    end
  end

  test "an inherited token splits an enclosing vault span in either input order" do
    text = "é123-45-6789東京"
    spans = [span(:street_address, 0, byte_size(text)), span(:us_ssn, 2, 13)]
    assert {:ok, addresses} = Memory.start_link()
    assert {:ok, restricted} = Memory.start_link()

    operators = %{
      default: %{type: :pseudonymize, vault: restricted},
      street_address: %{type: :pseudonymize, vault: addresses}
    }

    for input <- [spans, Enum.reverse(spans)], policy <- [:none, :prefer_longer, :aggressive] do
      opts = [operators: operators, conflict_strategy: policy]

      assert {:ok, %{items: [left, ssn, right], text: safe}} =
               Obscura.anonymize(text, input, opts)

      assert {:ok, %{value: "é"}} = Vault.lookup_token(addresses, left.replacement)
      assert {:ok, %{value: "東京"}} = Vault.lookup_token(addresses, right.replacement)
      assert {:ok, %{value: "123-45-6789"}} = Vault.lookup_token(restricted, ssn.replacement)
      assert {:ok, partial} = Obscura.rehydrate(safe, vault: addresses)
      assert partial == "é" <> ssn.replacement <> "東京"
      assert {:ok, ^text} = Obscura.rehydrate(partial, vault: restricted)
    end
  end

  test "a crossing mask hides the shared bytes and keeps them out of the token" do
    assert {:ok, vault} = Memory.start_link()
    operators = %{street_address: %{type: :mask, keep_last: 4}, us_ssn: %{type: :pseudonymize}}
    spans = [span(:street_address, 0, 8), span(:us_ssn, 4, 15)]
    opts = [vault: vault, operators: operators]
    assert {:ok, %{items: [mask, token]}} = Obscura.anonymize("abc 123-45-6789", spans, opts)
    assert mask.replacement == "********"
    assert {:ok, %{value: "45-6789"}} = Vault.lookup_token(vault, token.replacement)
  end

  test "crossing pseudonyms protect the entire source and can be rehydrated" do
    text = "Alice alice@example.com"
    spans = [span(:person, 0, 11), span(:email, 6, 23)]
    assert {:ok, vault} = Memory.start_link()

    assert {:ok, %{text: safe, items: [prefix, email]}} =
             Obscura.anonymize(text, spans,
               operators: %{default: %{type: :pseudonymize}},
               vault: vault
             )

    assert prefix.operator == :pseudonymize
    assert email.operator == :pseudonymize
    refute safe =~ "Alice"
    refute safe =~ "alice@example.com"
    assert {:ok, ^text} = Obscura.rehydrate(safe, vault: vault)
  end

  test "partial masks keep their original boundaries and cover the remaining tail separately" do
    spans = [span(:email, 0, 5), span(:phone, 3, 6)]

    assert {:ok, %{text: "****e[REDACTED]!", items: [mask, tail]}} =
             Obscura.anonymize("abcdef!", spans,
               operators: %{email: %{type: :mask, keep_last: 1}}
             )

    assert {mask.source_byte_start, mask.source_byte_end} == {0, 5}
    assert {tail.source_byte_start, tail.source_byte_end} == {5, 6}

    assert {:ok, %{text: "****e[REDACTED]!"}} =
             Obscura.anonymize("abcdef!", spans,
               conflict_strategy: :prefer_longer,
               operators: %{email: %{type: :mask, keep_last: 1}}
             )
  end

  property "no mask can expose bytes reserved for deletion" do
    range = tuple({member_of([:person, :email]), integer(0..24), integer(1..8)})
    operators = %{default: %{type: :mask, keep_last: 4}, email: %{type: :redact}}

    check all(ranges <- list_of(range, max_length: 20)) do
      spans = for {entity, a, n} <- ranges, do: span(entity, a, a + n)
      deleted = for {:email, a, n} <- ranges, i <- a..(a + n - 1), into: MapSet.new(), do: i

      assert {:ok, %{items: items}} =
               Obscura.anonymize(String.duplicate("x", 32), spans, operators: operators)

      removed =
        for item <- items,
            item.operator == :redact,
            i <- item.source_byte_start..(item.source_byte_end - 1),
            do: i

      assert removed == Enum.sort(deleted)
    end
  end

  property "duplicate obligations and shorter peers never truncate a coverage interval" do
    range = tuple({integer(0..64), integer(1..12)})

    check all(ranges <- list_of(range, max_length: 40)) do
      requests = for {a, n} <- ranges, do: CoverageSpan.new(a, a + n)
      peers = for {a, _} <- ranges, do: CoverageSpan.new(a, a + 1)
      expected = for {a, n} <- ranges, i <- a..(a + n - 1), into: MapSet.new(), do: i

      merged = CoverageSpan.union(peers ++ requests ++ Enum.reverse(requests))
      actual = for span <- merged, i <- span.byte_start..(span.byte_end - 1), do: i

      assert actual == Enum.sort(expected)
      assert merged == CoverageSpan.union(requests)
      assert merged == CoverageSpan.union(merged)
    end
  end

  property "implicit operators and full replacements preserve the union of requested bytes" do
    range = tuple({member_of([:person, :phone, :email]), integer(0..24), integer(1..8)})

    check all(ranges <- list_of(range, max_length: 20)) do
      spans = for {entity, a, n} <- ranges, do: span(entity, a, a + n)
      expected = for {_, a, n} <- ranges, i <- a..(a + n - 1), into: MapSet.new(), do: i

      for opts <- [
            [],
            [operators: %{default: %{type: :redact}}],
            [operators: %{phone: %{type: :mask}}],
            [operators: %{default: %{type: :mask}}],
            [conflict_strategy: :none],
            [conflict_strategy: :presidio_like]
          ] do
        assert {:ok, %{items: items}} = Obscura.anonymize(String.duplicate("x", 32), spans, opts)
        actual = for item <- items, i <- item.source_byte_start..(item.source_byte_end - 1), do: i
        assert actual == Enum.sort(expected)
      end
    end
  end
end
