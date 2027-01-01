defmodule Obscura.Context.LabelTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.PatternDefinition

  defp rule(overrides \\ []) do
    [
      name: :staff,
      entity: :employee_id,
      patterns: [%{name: :numeric, regex: ~r/\b[0-9]{6}\b/u, score: 0.75}],
      context: ["employee ID", "employee no.", "staff_id"],
      context_policy: [require_label: true]
    ]
    |> Keyword.merge(overrides)
    |> PatternDefinition.new!()
  end

  defp options(rule), do: [entities: [:employee_id], recognizers: [rule]]

  test "the documented employee ID operator preserves the order number" do
    opts =
      options(rule()) ++ [operators: %{employee_id: %{type: :replace, value: "[EMPLOYEE_ID]"}}]

    assert {:ok, result} = Obscura.redact("Employee ID: 483921, order: 672184", opts)
    assert result.text == "Employee ID: [EMPLOYEE_ID], order: 672184"
  end

  property "reordering fields and repeating a value cannot transfer its label" do
    opts = options(rule())

    check all(
            fields <-
              list_of(member_of(["staff_id=", "Order: ", "Employee ID is ", "Ticket #"]),
                min_length: 1,
                max_length: 12
              ),
            gap <- member_of([" | ", ", ", "\n", "\r\n", " — "]),
            value <- integer(100_000..999_999)
          ) do
      text = Enum.map_join(fields, gap, &"#{&1}#{value}")

      expected =
        Enum.map_join(fields, gap, fn
          label when label in ["staff_id=", "Employee ID is "] -> label <> "[REDACTED]"
          label -> label <> Integer.to_string(value)
        end)

      assert {:ok, %{text: ^expected}} = Obscura.redact(text, opts)
    end
  end

  test "the label belongs to one occurrence, including in batch analysis" do
    texts = ["Order: 483921, employee id: 483921", "Order: 483921", "staff_id=483921"]
    opts = options(rule())

    assert {:ok, [[first], [], [last]]} = Obscura.analyze_many(texts, opts)
    assert first.byte_start == byte_size("Order: 483921, employee id: ")
    assert last.byte_start == byte_size("staff_id=")

    assert {:ok, %{text: "Order: 483921, employee id: [REDACTED]"}} =
             Obscura.redact(hd(texts), opts)
  end

  test "literal Unicode aliases, byte offsets and explanation without source text" do
    opts =
      options(rule(context: ["mémbré [ID]", "staff no."])) ++ [include_text: false, explain: true]

    prefix = "😊 MÉMBRÉ [id] # "
    assert {:ok, [hit]} = Obscura.analyze(prefix <> "123456", opts)
    assert hit.byte_start == byte_size(prefix)
    assert hit.byte_end == byte_size(prefix) + 6
    assert hit.metadata.char_start == String.length(prefix)
    assert hit.metadata.context_label == "mémbré [ID]"
    assert hit.explanation.metadata.context_label == "mémbré [ID]"
    assert hit.text == nil

    for text <- ["staff noX 123456", "mémbré I 123456", "元staff no. 123456", "x-staff no. 123456"] do
      assert {:ok, []} = Obscura.analyze(text, opts)
    end
  end

  test "the inclusive gap limit covers the entire separator" do
    opts = options(rule(context_policy: [require_label: true, max_gap: 4]))

    for gap <- [":", " :  ", " is ", "\t=\t", "#", "    "] do
      assert {:ok, [_]} = Obscura.analyze("Employee ID" <> gap <> "123456", opts)
    end

    for gap <- ["", "  :  ", " is  ", "\n", "\r", "\r\n", "\u2028", " order: ", " / "] do
      assert {:ok, []} = Obscura.analyze("Employee ID" <> gap <> "123456", opts)
    end
  end

  test "global context, substring mode and policy overrides cannot admit an unrelated value" do
    opts =
      options(rule()) ++
        [
          context: ["order"],
          context_match: :substring,
          context_policies: %{employee_id: [context_words: ["ticket"]]}
        ]

    assert {:ok, [hit]} =
             Obscura.analyze("order 672184, employee ID: 483921, ticket 672184", opts)

    assert hit.text == "483921"
  end

  test "only labeled values reach either validation hook, and validation can still reject them" do
    owner = self()

    opts =
      options(
        rule(
          invalidate: fn value ->
            send(owner, {:invalidate, value})
            false
          end,
          validate: fn value ->
            send(owner, {:validate, value})
            value != "000000"
          end
        )
      )

    assert {:ok, []} = Obscura.analyze("Employee ID: 000000, order: 672184", opts)
    assert_received {:invalidate, "000000"}
    assert_received {:validate, "000000"}
    refute_received {:invalidate, "672184"}
    refute_received {:validate, "672184"}
  end

  test "label evidence survives disabled boosts but does not bypass thresholds or allow lists" do
    opts = options(rule(metadata: %{requires_context: true})) ++ [context_boost: 0.0]
    text = "Employee ID: 123456"
    assert {:ok, [%{score: 0.75}]} = Obscura.analyze(text, opts)
    assert {:ok, []} = Obscura.analyze(text, opts ++ [score_threshold: 0.8])

    assert {:ok, []} =
             Obscura.analyze(
               text,
               opts ++ [allow_list: [%{entity: :employee_id, values: ["123456"]}]]
             )
  end

  test "match offsets preserve lookbehind and document anchors without searching ahead" do
    for {regex, expected} <- [
          {~r/(?<=ID )([0-9]{6})/iu, ["483921"]},
          {~r/\A[0-9]{6}/, []},
          {~r/(?<!ID )[0-9]{6}/, []},
          {~r/order: \K[0-9]{6}/, []}
        ] do
      opts = options(rule(patterns: [%{name: :number, regex: regex, score: 0.9}]))
      assert {:ok, found} = Obscura.analyze("Employee ID 483921, Employee ID order: 672184", opts)
      assert Enum.map(found, & &1.text) == expected
    end
  end

  test "each interpretation of punctuation respects the gap limit and prefers the full separator" do
    pattern = %{name: :number, regex: ~r/#?[0-9]{6}/, score: 0.9}

    for {limit, expected} <- [{1, ["#483921"]}, {2, ["483921"]}] do
      opts =
        options(rule(patterns: [pattern], context_policy: [require_label: true, max_gap: limit]))

      assert {:ok, found} = Obscura.analyze("Employee ID #483921", opts)
      assert Enum.map(found, & &1.text) == expected
      assert {:ok, []} = Obscura.analyze("Employee ID   #483921", opts)
    end
  end

  test "the IS prefix retry respects the whitespace limit and never crosses a line" do
    pattern = %{name: :department, regex: ~r/\b[A-Z]{2} [0-9]{6}\b/, score: 0.9}
    opts = options(rule(patterns: [pattern], context_policy: [require_label: true, max_gap: 1]))

    assert {:ok, [%{text: "IS 483921"}]} = Obscura.analyze("Employee ID\tIS 483921", opts)

    assert {:ok, %{text: "Employee ID [REDACTED]"}} =
             Obscura.redact("Employee ID IS 483921", opts)

    for gap <- ["  ", "\t ", "\n", "\r\n", " is "] do
      assert {:ok, []} = Obscura.analyze("Employee ID" <> gap <> "IS 483921", opts)
    end
  end

  test "a longer label ending in is does not hide a shorter label's department prefix" do
    pattern = %{name: :department, regex: ~r/\b[A-Z]{2} [0-9]{6}\b/, score: 0.9}
    aliases = ["Employee ID is", "Employee ID"]
    opts = options(rule(context: aliases, patterns: [pattern]))

    assert {:ok, [prefix, verb]} =
             Obscura.analyze("Employee ID IS 483921, Employee ID is HR 123456", opts)

    assert prefix.text == "IS 483921"
    assert prefix.metadata.context_label == "Employee ID"
    assert verb.text == "HR 123456"
    assert verb.metadata.context_label == "Employee ID is"
  end

  test "overlapping aliases validate each value once in document order" do
    owner = self()

    recorder = fn value ->
      send(owner, {:validated, value})
      true
    end

    opts =
      options(
        rule(
          context: ["employee ID", "ID"],
          validate: recorder,
          patterns: [%{name: :number, regex: ~r/\b(?:[A-Z]{2} )?[0-9]{6}\b/, score: 0.9}]
        )
      )

    text = "Employee ID 483921, order 123456, Employee ID 672184"
    assert {:ok, [first, second]} = Obscura.analyze(text, opts)
    assert first.metadata.context_label == "employee ID"
    assert second.text == "672184"
    assert_received {:validated, first_value}
    assert first_value == "483921"
    assert_received {:validated, "672184"}
    refute_received {:validated, _}
  end

  test "a rejected whole match is not validated again through another alias" do
    owner = self()

    employee =
      rule(
        context: ["Employee ID", "Employee ID is"],
        patterns: [%{name: :department, regex: ~r/\b[A-Z]{2} [0-9]{6}\b/, score: 0.9}],
        validate: fn value ->
          send(owner, {:validated, value})
          false
        end
      )

    assert {:ok, []} = Obscura.analyze("Employee ID is IS 483921", options(employee))
    assert_received {:validated, "IS 483921"}
    refute_received {:validated, _}
  end

  test "invalid policies and labels fail at construction" do
    for policy <- [
          nil,
          false,
          [],
          [require_label: false],
          [require_label: :yes],
          [require_label: true, max_gap: 0],
          [require_label: true, max_gap: 2.5],
          [require_label: true, max_gapp: 2],
          [require_label: true, require_label: true]
        ] do
      assert_raise ArgumentError, fn -> rule(context_policy: policy) end
    end

    for labels <- [[], [""], ["  "], [" ID"], ["ID "], ["a\nb"], ["a\u2028b"], [<<255>>]] do
      assert_raise ArgumentError, fn -> rule(context: labels) end
    end
  end
end
