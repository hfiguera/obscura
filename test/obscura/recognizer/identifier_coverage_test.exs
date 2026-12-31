defmodule Obscura.Recognizer.IdentifierCoverageTest do
  use ExUnit.Case, async: true

  alias Obscura.Spacy.Serving
  alias Obscura.Vault

  @email_cases Path.expand("../../../eval/identifiers/emails.exs", __DIR__)
  @external_resource @email_cases
  @emails elem(Code.eval_file(@email_cases), 0)
  @ssns ["321.54.6789", "321 54 6789", "321546789", "321 546 789"]
  @international [
    "+49 30 901820",
    "+61 2 9374 4000",
    "+44 7911 123456",
    "+55 11 91234-5678",
    "+49(0)123 4567890",
    "+34.612.345.678"
  ]

  test "default and prepared Fast use complete source byte ranges" do
    {:ok, profile} = Obscura.Profile.prepare(:fast)
    for options <- [[], [profile: profile]], do: check_identifiers(options)
  end

  @tag :spacy_model
  test "a prepared Efficient runtime uses the same rules alongside native predictions" do
    {:ok, profile} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      check_identifiers(profile: profile)
      text = "I met Maya Chen in Seattle. Her email is josé.garcía@example.org."
      assert {:ok, matches} = Obscura.analyze(text, profile: profile)
      assert Enum.any?(matches, &(&1.entity == :email and &1.text == "josé.garcía@example.org"))
      assert Enum.any?(matches, &(&1.entity == :person and &1.text == "Maya Chen"))
    after
      Serving.stop(profile.resources.spacy)
    end
  end

  test "quotes, field separators and query parameters stay outside email operators" do
    text = "Email='o'connor@example.org',to=josé@example.org&lang=fr"
    assert {:ok, result} = Obscura.redact(text, entities: [:email])
    assert result.text == "Email='[EMAIL]',to=[EMAIL]&lang=fr"

    for address <- ["a@foo..example", "a@foo-.example", "a@-bücher.de", "a@foo.1a"] do
      assert {:ok, []} = Obscura.analyze(address, entities: [:email])
    end
  end

  test "long punctuation runs do not prevent a later email from matching" do
    prefix = String.duplicate("a!", 20_000) <> " "
    assert_match_at(prefix, "o'connor@example.org", :email, [])
  end

  test "the name and email operators receive separate fields" do
    text = "Full name: Maya Chen José.García@example.org"
    opts = [entities: [:person, :email]]
    assert {:ok, [name, email]} = Obscura.analyze(text, opts)
    assert name.text == "Maya Chen"
    assert email.text == "José.García@example.org"
  end

  test "default and explicit field policies take precedence over scanning string leaves" do
    input = %{ssn: "321546789", note: "SSN: 321546789", contact: "Mobile: +49 30 901820"}
    assert {:ok, result} = Obscura.redact(input, field_policies: %{contact: :drop})
    assert result.data == %{ssn: "[REDACTED]", note: "SSN: [US_SSN]"}

    assert {:ok, scanned} = Obscura.redact(input, field_policies: %{ssn: :traverse})
    assert scanned.data == %{ssn: "321546789", note: "SSN: [US_SSN]", contact: "Mobile: [PHONE]"}
  end

  test "international email allow lists and vaults compare and restore original text" do
    {:ok, vault} = Vault.Memory.start_link()
    ops = %{email: %{type: :pseudonymize, vault: vault}}
    opts = [entities: [:email], operators: ops, include_text: false]

    for email <- @emails do
      text = "📨 <#{email}>"
      assert {:ok, result} = Obscura.redact(text, opts)
      assert [item] = result.items
      assert {:ok, %{value: ^email}} = Vault.lookup_token(vault, item.replacement)
      assert {:ok, ^text} = Obscura.rehydrate(result.text, vault: vault)
      allow = [%{entity: :email, values: [email]}]
      assert {:ok, %{text: ^text}} = Obscura.redact(text, opts ++ [allow_list: allow])
    end
  end

  test "SSN labels apply only to the next value on the same line" do
    for prefix <- ["SSN: ", "ssn #", "SSN No. ", "Social security number is ", "SSN="],
        ssn <- @ssns do
      assert_match_at(prefix, ssn, :us_ssn, [])
    end

    for prefix <- ["", "Order: ", "SSN: order ", "SSN:\n", "notssn: ", "SSN id: "],
        ssn <- @ssns do
      assert {:ok, []} = Obscura.analyze(prefix <> ssn, entities: [:us_ssn])
    end

    for value <- [
          "000123456",
          "666 54 6789",
          "999.12.3456",
          "321 006 789",
          "321540000",
          "3215467890",
          "321 54.6789",
          "321546789-1",
          "321546789x"
        ] do
      assert {:ok, []} = Obscura.analyze("SSN: " <> value, entities: [:us_ssn])
    end

    assert_match_at("", "321-54-6789", :us_ssn, [])
  end

  test "national phones require immediate context and explicit validators retain veto power" do
    for value <- [
          "1 (415) 555-0123",
          "0207 123 4567",
          "02 9374 4000",
          "(0123) 456 7890",
          "0412-345-678",
          "07911123456"
        ] do
      assert_match_at("Mobile: ", value, :phone, [])
    end

    for value <- ["0207 123 4567", "02 9374 4000", "0412-345-678", "07911123456"] do
      assert {:ok, []} = Obscura.analyze("Order: " <> value, entities: [:phone])
    end

    for value <- @international do
      assert {:ok, []} =
               Obscura.analyze("Call " <> value,
                 entities: [:phone],
                 phone_validator: fn _ -> false end
               )
    end
  end

  test "other implementations and the legacy spaCy alias retain their rules" do
    for profile <- [:context, :hybrid_ner_tner_conservative, :spacy_cpu] do
      opts = if profile == :spacy_cpu, do: [spacy_serving: self()], else: []
      opts = [profile: profile, entities: [:email, :phone, :us_ssn]] ++ opts
      assert {:ok, []} = Obscura.analyze("SSN: 321546789, mobile: +49 30 901820", opts)
      assert {:ok, [%{text: "neil@example.org"}]} = Obscura.analyze(hd(@emails), opts)
    end
  end

  defp check_identifiers(opts) do
    for value <- @emails, do: assert_match_at("📨 ", value, :email, opts)
    for value <- @ssns, do: assert_match_at("Zoë — SSN: ", value, :us_ssn, opts)

    for value <- @international, suffix <- ["", " ext. 42"] do
      assert_match_at("☎ ", value <> suffix, :phone, opts)
    end
  end

  defp assert_match_at(prefix, value, entity, options) do
    suffix = "; PIN: 9845"
    input = prefix <> value <> suffix
    opts = [entities: [entity]] ++ options
    assert {:ok, [%{entity: ^entity, text: ^value} = match]} = Obscura.analyze(input, opts)
    assert {match.byte_start, match.byte_end} == {byte_size(prefix), byte_size(prefix <> value)}

    assert {:ok, [[%{text: nil} = hidden]]} =
             Obscura.analyze_many([input], opts ++ [include_text: false])

    assert {hidden.start, hidden.end} == {match.byte_start, match.byte_end}
    assert {:ok, result} = Obscura.redact(input, opts ++ [include_text: false])
    assert result.text == prefix <> "[#{String.upcase(to_string(entity))}]" <> suffix
  end
end
