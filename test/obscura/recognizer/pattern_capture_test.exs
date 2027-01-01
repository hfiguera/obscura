defmodule Obscura.Recognizer.PatternCaptureTest do
  use ExUnit.Case, async: true

  alias Obscura.Recognizer.PatternDefinition
  alias Obscura.Vault

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, %{entity: :employee_id}, %{owner: owner}) do
      send(owner, {:read, value})
      {:ok, "[ID]"}
    end
  end

  defp options(regex, capture, opts \\ []) do
    rule =
      PatternDefinition.new!(
        [
          name: :staff,
          entity: :employee_id,
          patterns: [%{name: :badge, regex: regex, score: 0.95, capture: capture}]
        ] ++ opts
      )

    [entities: [:employee_id], recognizers: [rule]]
  end

  test "the documented employee rule selects the value only" do
    opts = options(~r/\bEmployee ID[: ]+(?<value>[0-9]{6})\b/iu, "value")
    assert {:ok, result} = Obscura.redact("Employee ID: 483921, order: 672184", opts)
    assert result.text == "Employee ID: [REDACTED], order: 672184"
    assert {:ok, []} = Obscura.analyze("FormerEmployee ID: 483921", opts)
  end

  test "invalid selectors fail at construction without including caller text" do
    for selector <- ["unknown-secret", "", :value, nil, false, 0, -1, 2, 1.5, [1]] do
      error = assert_raise ArgumentError, fn -> options(~r/(?<value>\d+)/, selector) end
      assert Exception.message(error) =~ "capture"
      refute Exception.message(error) =~ "unknown-secret"
    end

    assert_raise ArgumentError, fn -> options(~r/(?:abc)/, 1) end
    assert_raise ArgumentError, fn -> options(~r/(?J)(?<val>a)|(?<val>b)/, "val") end
  end

  test "missing and empty optional groups never fall back to the full match" do
    validator = fn value ->
      send(self(), {:seen, value})
      true
    end

    opts = options(~r/ID=(?:(?<value>[0-9]*)|none);/, "value", validate: validator)
    text = "ID=none; ID=; ID=483921;"
    assert {:ok, %{text: "ID=none; ID=; ID=[REDACTED];"}} = Obscura.redact(text, opts)
    assert_received {:seen, "483921"}
    refute_received {:seen, _}
  end

  test "uses exact Unicode offsets even when the surrounding text repeats the value" do
    prefix = "📩 e\u0301: Å7 ("
    input = prefix <> "Å7) Å7"
    opts = options(~r/Å7 \((Å7)\) Å7/u, 1)
    assert {:ok, [hit]} = Obscura.analyze(input, opts ++ [include_text: false, explain: true])
    assert hit.text == nil
    assert hit.byte_start == byte_size(prefix)
    assert hit.byte_end == byte_size(prefix <> "Å7")
    assert hit.metadata.char_start == length(String.codepoints(prefix))
    assert hit.metadata.char_end == length(String.codepoints(prefix)) + 2
    assert hit.explanation.metadata.capture == 1

    assert {:ok, %{text: ^input}} =
             Obscura.redact(input, opts ++ [include_text: false, allow_list: [%{values: ["Å7"]}]])

    assert {:ok, %{text: "📩 e\u0301: Å7 ([REDACTED]) Å7"}} = Obscura.redact(input, opts)
  end

  test "a built-in can redact another value inside the surrounding match" do
    opts = options(~r/ID=(\d+), contact: \S+/, 1)
    opts = Keyword.put(opts, :entities, [:employee_id, :email])
    input = "ID=483921, contact: me@example.org"
    assert {:ok, result} = Obscura.redact(input, opts)
    assert result.text == "ID=[REDACTED], contact: [EMAIL]"
    assert Enum.map(result.items, & &1.entity) == [:employee_id, :email]
  end

  test "a missing optional capture still leaves the next anchored value eligible" do
    opts =
      options(~r/(?:none|#(?<id>\d+))/, "id",
        context: ["Ticket"],
        context_policy: [require_label: true]
      )

    input = "Ticket none, Ticket #483921, order #672184"

    assert {:ok, %{text: "Ticket none, Ticket #[REDACTED], order #672184"}} =
             Obscura.redact(input, opts)
  end

  test "validators, custom operators and reversible vaults receive only the selected bytes" do
    {:ok, vault} = Vault.Memory.start_link()
    owner = self()

    opts =
      options(~r/staff=HR-(?<id>\d+);private/, "id",
        validate: fn value ->
          send(owner, {:validate, value})
          true
        end,
        invalidate: fn value ->
          send(owner, {:invalidate, value})
          false
        end
      )

    input = "staff=HR-483921;private"
    reader = %{type: :custom, module: Reader, options: %{owner: owner}}

    assert {:ok, %{text: "staff=HR-[ID];private"}} =
             Obscura.redact(
               input,
               opts ++ [operators: %{employee_id: reader}, include_text: false]
             )

    assert_received {:validate, "483921"}
    assert_received {:invalidate, "483921"}
    assert_received {:read, "483921"}
    refute_received {_, _}

    ops = %{employee_id: %{type: :pseudonymize, vault: vault}}
    assert {:ok, result} = Obscura.redact(input, opts ++ [operators: ops])
    assert [item] = result.items
    assert result.text == "staff=HR-" <> item.replacement <> ";private"
    assert {:ok, %{value: "483921"}} = Vault.lookup_token(vault, item.replacement)
    assert {:ok, ^input} = Obscura.rehydrate(result.text, vault: vault)
  end

  test "captures outside the full match and split UTF-8 bytes fail before validation" do
    for {regex, input} <- [
          {~r/(?<=(secret))ID/, "secretID"},
          {~r/ID(?=(secret))/, "IDsecret"},
          {~r/(.)./, "Å"}
        ] do
      opts =
        options(regex, 1,
          validate: fn value ->
            send(self(), {:seen, value})
            true
          end
        )

      assert {:error, {:recognizer_failed, :staff, :invalid_capture}} =
               Obscura.redact(input, opts)

      refute_received {:seen, _}
    end
  end

  test "patterns without capture keep the entire regex match in a mixed definition" do
    rule =
      PatternDefinition.new!(
        name: :staff,
        entity: :employee_id,
        patterns: [
          %{name: :legacy, regex: ~r/HR-(\d+)/, score: 0.99},
          %{name: :field, regex: ~r/ID=(\d+)/, score: 0.95, capture: 1}
        ]
      )

    assert {:ok, %{text: "[REDACTED] ID=[REDACTED]"}} =
             Obscura.redact("HR-123 ID=456", entities: [:employee_id], recognizers: [rule])
  end
end
