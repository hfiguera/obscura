defmodule Obscura.Recognizer.PhoneHybridTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Spacy.Serving
  alias Obscura.Vault

  @opts [entities: [:phone], phone_parser: :hybrid, include_text: false]
  @intl "+358 50 123 4567"

  test "the parser checks ambiguous formats without changing deterministic hits" do
    for text <- ["Phone: 555 0124", "202-555-0188", "+44 7911 123456", "Fax: 555-0001"] do
      assert {:ok, [_] = matches} = Obscura.analyze(text, entities: [:phone], include_text: false)
      assert {:ok, ^matches} = Obscura.analyze(text, @opts)
    end

    assert {:ok, []} = Obscura.analyze(@intl, entities: [:phone])
    assert {:ok, [match]} = Obscura.analyze(@intl, @opts ++ [explain: true])
    assert match.text == nil
    assert match.metadata.validation == :ex_phone_number
    assert match.explanation.pattern == :regional_phone
    refute Map.has_key?(match.metadata, :phone_e164)
    refute Map.has_key?(match.explanation.metadata, :phone_e164)
  end

  test "regional validation cleans up monitors and leaves caller messages alone" do
    Process.flag(:trap_exit, true)
    before = Process.info(self(), :monitors)
    send(self(), :unrelated)

    assert {:ok, [_, _]} = Obscura.analyze(@intl <> "; " <> @intl, @opts)

    assert {:ok, []} =
             Obscura.analyze("Reach me on 02079460958", @opts ++ [phone_regions: ["US"]])

    assert Process.info(self(), :monitors) == before
    assert_received :unrelated
    refute_received {:DOWN, _, :process, _, _}
    refute_received {:EXIT, _, _}
  end

  test "national candidates need a matching region and phone evidence" do
    text = "Reach me on 02079460958"
    assert {:ok, []} = Obscura.analyze(text, @opts ++ [phone_regions: ["US"]])
    assert {:ok, [match]} = Obscura.analyze(text, @opts ++ [phone_regions: ["GB"]])
    assert match.metadata.phone_region == "GB"
    assert {:ok, [_]} = Obscura.analyze(@intl, @opts ++ [phone_regions: ["US"]])
    assert {:ok, []} = Obscura.analyze("02079460958", @opts)
    assert {:ok, [_]} = Obscura.analyze("(415)555-0123", @opts)
    assert {:ok, []} = Obscura.analyze("Invoice: (415)555-0123", @opts)
  end

  test "early format checks ignore extensions and preserve the following phone" do
    for field <- ["321-54-6789", "2026-06-07", "192.168.0.1", "20260101"],
        extension <- ["x42", " EXT. 023", " extension 89"] do
      prefix = "Contact: " <> field <> extension <> "; "
      text = prefix <> @intl <> extension
      assert {:ok, [hit]} = Obscura.analyze(text, @opts)
      assert {hit.start, hit.end} == {byte_size(prefix), byte_size(text)}
    end
  end

  test "trailing labels require a field boundary and cannot start the next field" do
    opts = @opts ++ [phone_regions: ["GB"]]
    number = "02079 460958"
    prefix = String.duplicate("☏", 24) <> "; "
    suffix = " mobile " <> String.duplicate("☏", 24)
    assert {:ok, [hit]} = Obscura.analyze(prefix <> number <> suffix, opts)
    assert hit.metadata.validation == :ex_phone_number
    assert hit.start == byte_size(prefix)
    assert {:ok, []} = Obscura.analyze("Unrelated " <> number <> suffix, opts)
    assert {:ok, []} = Obscura.analyze(prefix <> number <> " mobile:", opts)
  end

  property "a complete international match includes the extension and preserves adjacent fields" do
    check all(
            prefix <- member_of(["Zoë — ", "📞\nContact: ", "電話：", ""]),
            ext <- member_of(["", " ext. 42", "x42", " extension 123"]),
            suffix <- member_of(["; PIN: 3214", "\r\nID: 4321", ". Email: robin@example.org"])
          ) do
      number = @intl <> ext
      text = prefix <> number <> suffix
      assert {:ok, [[match]]} = Obscura.analyze_many([text], @opts)
      assert {match.start, match.end} == {byte_size(prefix), byte_size(prefix <> number)}
      assert {:ok, result} = Obscura.redact(text, @opts)
      assert result.text == prefix <> "[PHONE]" <> suffix
    end
  end

  test "prefix recovery passes only the complete phone to a reversible operator" do
    {:ok, vault} = Vault.Memory.start_link()
    number = "1 (415) 555-0123"
    opts = @opts ++ [operators: %{phone: %{type: :pseudonymize, vault: vault}}]
    assert {:ok, result} = Obscura.redact("📞 " <> number <> ", PIN: 1234", opts)
    assert [item] = result.items
    assert {:ok, %{value: ^number}} = Vault.lookup_token(vault, item.replacement)

    assert {:ok, %{text: text}} =
             Obscura.redact(number, @opts ++ [allow_list: [%{entity: :phone, values: [number]}]])

    assert text == number
  end

  test "do not merge distinct numbers or consume trailing numeric fields" do
    for text <- ["202-555-0188 415-555-0123", "Call 202-555-0188 100"] do
      assert {:ok, result} = Obscura.redact(text, @opts)
      assert {:ok, ^result} = Obscura.redact(text, entities: [:phone], include_text: false)
    end
  end

  test "junk, dates, structured IDs and unrelated numeric fields stay out of the fallback" do
    for text <- [
          "SSN: 012 345 678",
          "Contact: 2026-06-07 09:15",
          "Call 123456789",
          "Mobile: 9876543210",
          "Phone: 20260101",
          "Phone: 11111111",
          "Phone: 192.168.0.1",
          "Call: 321-54-6789",
          "Contact 4111 1111 1111 1111",
          "Contact: 02079\n460958",
          "Order: 02079460958",
          "Phone: 02079460958ABC"
        ] do
      assert {:ok, []} = Obscura.analyze(text, @opts)
    end
  end

  test "reject incompatible policies and keep explicit parser behavior independent" do
    assert {:error, :invalid_phone_validator} =
             Obscura.analyze(@intl, @opts ++ [phone_validator: fn _ -> false end])

    assert {:error, :invalid_phone_parser} = Obscura.analyze(@intl, @opts ++ [profile: :context])
    assert {:ok, []} = Obscura.analyze(@intl, entities: [:phone], phone_parser: fn _ -> false end)
    assert {:ok, %{data: %{note: "[PHONE]"}}} = Obscura.redact(%{note: @intl}, @opts)
  end

  @tag :spacy_model
  test "the prepared Efficient profile uses the same fallback beside native NER" do
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      text = "I met Maya Chen in Seattle. Call " <> @intl
      assert {:ok, hits} = Obscura.analyze(text, profile: runtime, phone_parser: :hybrid)
      assert Enum.any?(hits, &(&1.entity == :phone and &1.text == @intl))
      assert Enum.any?(hits, &(&1.entity == :person and &1.text == "Maya Chen"))
    after
      Serving.stop(runtime.resources.spacy)
    end
  end
end
