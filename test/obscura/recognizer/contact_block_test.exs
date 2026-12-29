defmodule Obscura.Recognizer.ContactBlockTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Vault

  @opts [profile: :fast, entities: [:street_address], telemetry: false]

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, _) do
      send(self(), {:read, value})
      {:ok, "[READ]"}
    end
  end

  property "a section heading before a numbered list is not a street" do
    check all(
            heading <- member_of(["Steps", "Instructions", "Questions", "Contact Details"]),
            bullet <- member_of(["", "  ", "- ", "* "]),
            newline <- member_of(["\n", "\r\n"]),
            marker <- member_of(["1. ", "2) "])
          ) do
      input =
        Enum.join(
          ["📋 Notes", "Checklist", bullet <> "**#{heading}:**", marker <> "Review"],
          newline
        )

      assert {:ok, []} = Obscura.analyze(input, @opts)
      assert {:ok, %{text: ^input}} = Obscura.redact(input, @opts)
    end
  end

  property "known field labels and line breaks survive while values remain sealed" do
    check all(
            newline <- member_of(["\n", "\r\n"]),
            label <- member_of(["Name", "Full Name", "Address", "Phone", "Employee ID"]),
            value <- member_of(["Éva Díaz", "42 Oak Road", "東京", "ABC-9817"]),
            suffix <-
              member_of(["1. Inspect", "Mobile: 555-0100", "Desk: 1234", "+44 20 1234 5678"])
          ) do
      prefix = "📋 Résumé" <> newline <> "Contacts" <> newline
      first = "- **#{label}:** "
      second = newline <> "**City**: "
      ending = newline <> suffix
      input = prefix <> first <> value <> second <> "São Paulo" <> ending
      expected = prefix <> first <> "[REDACTED]" <> second <> "[REDACTED]" <> ending
      assert {:ok, [a, b] = spans} = Obscura.analyze(input, @opts ++ [include_text: false])
      assert Enum.all?(spans, &(&1.text == nil and &1.metadata.mixed_field))
      assert {a.byte_start, a.byte_end - a.byte_start} == :binary.match(input, value)
      assert {b.byte_start, b.byte_end - b.byte_start} == :binary.match(input, "São Paulo")
      assert {:ok, %{text: ^expected}} = Obscura.redact(input, @opts)

      assert {:ok, %{text: ^expected}} =
               Obscura.anonymize(input, spans,
                 operators: %{street_address: %{type: :custom, module: Reader}}
               )

      refute_received {:read, _}
    end
  end

  property "unknown keys and bold values never reach a reader or reversible operator" do
    check all(
            key <- member_of(["Alex Jones", "Private", "Secret Key"]),
            value <- member_of(["42 Oak Road", "Suite 19", "A01234567", "Márta"]),
            newline <- member_of(["\n", "\r\n"])
          ) do
      prefix = "Intro" <> newline <> "Details" <> newline
      suffix = newline <> "1. Start"
      input = prefix <> "**#{key}: #{value}**" <> suffix
      expected = prefix <> "**[REDACTED]: [REDACTED]**" <> suffix
      {:ok, vault} = Vault.Memory.start_link()

      for op <- [
            %{type: :pseudonymize, vault: vault},
            %{type: :mask, keep_last: 4},
            %{type: :custom, module: Reader}
          ] do
        assert {:ok, %{text: ^expected}} =
                 Obscura.redact(input, @opts ++ [operators: %{street_address: op}])
      end

      refute_received {:read, _}
      GenServer.stop(vault)
    end
  end

  test "an independently detected address or email retains its own protection" do
    input = "Notes\nDetails\n**Name:** Alex\n**Email:** ivy@example.org\n1. Start"

    opts = [
      profile: :fast,
      entities: [:street_address, :email],
      operators: %{email: %{type: :replace, value: "[MAIL]"}}
    ]

    assert {:ok, result} = Obscura.redact(input, opts)
    assert result.text == "Notes\nDetails\n**Name:** [REDACTED]\n**Email:** [MAIL]\n1. Start"
    assert {:ok, result} = Obscura.redact(input, profile: :fast, entities: [:email])
    assert result.text == String.replace(input, "ivy@example.org", "[EMAIL]")
    assert {:ok, result} = Obscura.redact("Notes\nDetails\n42 Oak Road\nMobile: 555", @opts)
    assert result.text == "Notes\nDetails\n[REDACTED]\nMobile: 555"
  end

  test "plain, malformed, inline and oversized blocks keep conservative coverage" do
    for body <- [
          "Name: Ada",
          "**Ada**",
          "**Name: Ada",
          "Note **Name:** Ada",
          Enum.map_join(1..25, "\n", &"**Name:** Person #{&1}"),
          "**Name:** " <> String.duplicate("x", 2049)
        ] do
      input = "Intro\nDetails\n" <> body <> "\nFax: 123"
      assert {:ok, %{text: "Intro\nDetails\n[REDACTED]\nFax: 123"}} = Obscura.redact(input, @opts)
    end
  end
end
