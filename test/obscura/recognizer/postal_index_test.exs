defmodule Obscura.Recognizer.PostalIndexTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Internal.CoverageSpan
  alias Obscura.Recognizer.{Address, Postal}

  defp addresses(text) do
    Address.analyze(text, profile: :deterministic_plus, include_text: false)
  end

  defp range_text(text, span) do
    binary_part(text, span.byte_start, span.byte_end - span.byte_start)
  end

  test "each anchor retains its own continuation budget even when the scans overlap" do
    text =
      String.duplicate(
        "Address: 15 Oak Street, Suite 7, Denver, CO 80203\nSSN: 123-45-6789\nEmail: robin@example.org\n\n",
        16
      )

    spans = addresses(text)
    assert Enum.count(spans) == 16
    [first, second | _] = spans
    assert Enum.count(first.coverage) == 25
    assert Enum.count(List.last(spans).coverage) == 3
    assert List.last(first.coverage).byte_end < List.last(second.coverage).byte_end

    required = Enum.flat_map(spans, & &1.coverage)
    assert Enum.count(required) == 308
    assert Enum.count(Enum.uniq(required)) == 63
    assert Enum.count(CoverageSpan.union(required)) == 48

    for span <- spans do
      assert {:ok, result} = Obscura.anonymize(text, [span])

      for range <- span.coverage do
        assert Enum.any?(result.items, fn item ->
                 item.source_byte_start <= range.byte_start and
                   item.source_byte_end >= range.byte_end
               end)
      end
    end
  end

  test "a contact card and a labeled address share coordinates but retain both patterns" do
    text = "Name: Alex Brown\r\nEmail: a@example.org\r\nAddress: 42 Oak Road\r\nPassport: A123456"
    [a, b] = addresses(text)
    assert a.metadata.pattern == :labeled_address
    assert b.metadata.pattern == :contact_card_address
    assert a.coverage == b.coverage
    assert Enum.map(a.coverage, &range_text(text, &1)) == ["42 Oak Road", " A123456"]
  end

  test "simple labels do not override credential boundaries or erase pending lines" do
    text = "Address: 12 Oak Lane\nSSN: 000-11-2222\nEmail: passport\nBuilding East\nSuite 51"
    [span] = addresses(text)

    assert Enum.map(span.coverage, &range_text(text, &1)) ==
             ["12 Oak Lane", "000-11-2222", " passport", "Building East", "Suite 51"]
  end

  property "shared line facts preserve the result of every independent scan in any order" do
    check all(
            endings <-
              list_of(
                member_of([
                  "",
                  "Suite 3",
                  "Jane Smith",
                  "City: São Paulo",
                  "Email: a@example.org",
                  "Passport: A12345678",
                  "SSN: 000-11-2222",
                  "Name: Jane | PIN: 1234",
                  "Unit",
                  "Denver, CO 80203",
                  "12345"
                ]),
                min_length: 2,
                max_length: 12
              ),
            newline <-
              member_of(["\n", "\r", "\r\n  ", "\n\n", "\n" <> String.duplicate(" ", 257)]),
            street <-
              member_of([
                "12 Oak Lane",
                "12 Oak Lane,",
                "12\nOak Lane",
                "12 Oak Lane | Name: Jane"
              ])
          ) do
      text = Enum.map_join(endings, newline, &("Address: " <> street <> newline <> &1))
      starts = for {pos, width} <- :binary.matches(text, "Address: "), do: pos + width
      solo = Map.new(starts, fn first -> {first, Postal.parse_many(text, [first])[first]} end)
      assert Postal.parse_many(text, starts) == solo
      assert Postal.parse_many(text, Enum.reverse(starts) ++ starts) == solo
    end
  end

  property "repeated streets protect each neighboring identifier even under address-only filtering" do
    check all(
            n <- integer(2..10),
            join <- member_of(["\n", "\r\n", "\n\n"]),
            first <- integer(1000..9999)
          ) do
      values = for i <- 1..n, do: "A" <> Integer.to_string(first + i)
      text = Enum.map_join(values, join, &("Address: 10 Oak Lane" <> join <> "Passport: " <> &1))

      opts = [
        profile: :fast,
        entities: [:street_address],
        operators: %{street_address: %{type: :mask, keep_last: 4}}
      ]

      assert {:ok, direct} = Obscura.redact(text, opts)

      assert {:ok, [analyzed]} =
               Obscura.analyze_many([text], Keyword.take(opts, [:profile, :entities]))

      assert {:ok, staged} = Obscura.anonymize(text, analyzed, operators: opts[:operators])
      assert direct.text == staged.text

      for value <- values do
        refute String.contains?(direct.text, value)

        assert Enum.any?(direct.items, fn item ->
                 item.operator == :replace and
                   binary_part(
                     text,
                     item.source_byte_start,
                     item.source_byte_end - item.source_byte_start
                   ) == value
               end)
      end
    end
  end
end
