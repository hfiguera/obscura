defmodule Obscura.Recognizer.PhoneCoverageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Vault

  @opts [profile: :fast, entities: [:phone], telemetry: false]

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, _) do
      send(self(), {:phone, value})
      {:ok, "[READ]"}
    end
  end

  property "international dialing prefixes and extensions belong to one phone operator" do
    check all(
            prefix <- member_of(["☎️ ", "Zoë — Fax: ", "📞\r\n> Mobile: "]),
            phone <-
              member_of([
                "001-415-555-0132",
                "+1 (415) 555-0132",
                "+44 (0)20 7123 4567",
                "+44 (20) 7123 4567",
                "0044 20 7123 4567",
                "+49 30 1234567",
                "+33 1 42 68 53 12",
                "+91 4155550132",
                "+442071234567",
                "+41 (0)22 555 01 23"
              ]),
            mark <- member_of(["x", " ext. ", " EXT ", " extension "]),
            digits <- integer(1..9_999_999),
            suffix <- member_of([". PIN: 92315", " | Email: ivy@example.org", "\r\nID: 95433"])
          ) do
      value = phone <> mark <> Integer.to_string(digits)
      assert_one_phone(prefix, value, suffix)
      input = prefix <> value <> suffix
      operators = %{phone: %{type: :custom, module: Reader}}
      assert {:ok, result} = Obscura.redact(input, Keyword.put(@opts, :operators, operators))
      assert result.text == prefix <> "[READ]" <> suffix
      assert_received {:phone, ^value}
      refute_received {:phone, _}
    end
  end

  property "local numbers require a directly attached phone cue" do
    check all(
            cue <- member_of(["Call me on ", "Mobile: ", "Phone:\r\n  ", "FAX=", "answering at "]),
            separator <- member_of([" ", "-", "."]),
            ending <- integer(1000..9999)
          ) do
      local = "526" <> separator <> Integer.to_string(ending)
      assert_one_phone(String.duplicate("📞", 20) <> cue, local, "; account: 93725")
      assert_one_phone("Contact\n", local, "-Office, Fax: unavailable")

      for prefix <- ["", "Order ", "Call about invoice ", "Phone: ID ", "ZIP: ", "Version "] do
        assert {:ok, []} = Obscura.analyze(prefix <> local, @opts)
      end
    end
  end

  property "phone cues never join neighboring fields or numeric fragments across lines" do
    check all(
            cue <- member_of(["Phone: ", "Fax: ", "Call me on "]),
            newline <- member_of(["\n", "\r\n"]),
            id <- integer(1000..9999)
          ) do
      for value <- [
            "2026-06-07 09:15",
            "29.07.1996 9:15",
            "2026 12 30 10:15",
            "1.2.345.#{id}",
            "98765-#{id}",
            "526#{newline}#{id}",
            "526-#{id}A",
            "526-#{id}-2",
            "Order 526 #{id}#{newline}Phone: n/a"
          ] do
        text = cue <> value
        assert {:ok, []} = Obscura.analyze(text, @opts)
        assert {:ok, %{text: ^text}} = Obscura.redact(text, @opts)
      end
    end
  end

  test "local groups and extensions keep their exact boundaries" do
    for number <- [
          "(415)555-0123",
          "415-555-0123 ext. 24",
          "555 0198x24",
          "555 0001",
          "5550124",
          "00442071234567",
          "02 912345",
          "03 632 924",
          "041 521 690",
          "0412 34 56 78",
          "0412 578 92 36",
          "020 7123 4567",
          "01.42.68.53.12"
        ] do
      assert_one_phone("☎ Phone: ", number, ".")
    end
  end

  test "short, repeated and sequential values are rejected even with a phone label" do
    for value <- ["52 32 91", "555 5555", "123-4567", "765 4321", "000-5124", "1234 5678"] do
      assert {:ok, []} = Obscura.analyze("Phone: " <> value, @opts)
    end
  end

  test "the default recognizes local phones and respects an explicit validator veto" do
    text = "Phone: 555 0124"
    assert {:ok, [%{text: "555 0124"}]} = Obscura.analyze(text, entities: [:phone])

    assert {:ok, []} =
             Obscura.analyze(text, Keyword.put(@opts, :phone_validator, fn _ -> false end))
  end

  test "the mask keeps only the intended suffix and the vault records only the number" do
    {:ok, vault} = Vault.Memory.start_link()
    number = "+44 (0)20 7123 4567"
    input = "Fax: " <> number <> " | Email: ivy@example.org"
    opts = [profile: :fast, entities: [:phone, :email]]
    ops = %{phone: %{type: :mask, keep_last: 4, char: "*"}}
    assert {:ok, masked} = Obscura.redact(input, Keyword.put(opts, :operators, ops))

    assert masked.text ==
             "Fax: " <> String.duplicate("*", byte_size(number) - 4) <> "4567 | Email: [REDACTED]"

    operators = %{phone: %{type: :pseudonymize, vault: vault}}
    assert {:ok, result} = Obscura.redact(input, Keyword.put(opts, :operators, operators))
    assert [phone, email] = result.items
    assert {:ok, %{value: ^number}} = Vault.lookup_token(vault, phone.replacement)
    assert email.replacement == "[REDACTED]"
    assert {:ok, %{size: 1}} = Vault.info(vault)
  end

  defp assert_one_phone(prefix, value, suffix) do
    text = prefix <> value <> suffix
    assert {:ok, [match]} = Obscura.analyze(text, @opts)
    assert match.text == value
    assert match.byte_start == byte_size(prefix)
    assert match.byte_end == byte_size(prefix <> value)
    assert {:ok, result} = Obscura.redact(text, Keyword.put(@opts, :include_text, false))
    assert result.text == prefix <> "[PHONE]" <> suffix
  end
end
