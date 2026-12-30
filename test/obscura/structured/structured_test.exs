defmodule Obscura.StructuredTest do
  use ExUnit.Case, async: true

  defmodule User do
    @derive {Obscura.Redactable,
             fields: [
               email: {:entity, :email},
               password_hash: :drop,
               profile: :traverse
             ]}
    defstruct [:email, :password_hash, :profile]
  end

  test "redacts nested maps, lists, keyword lists, and field policies" do
    input = %{
      user: %{email: "jane@example.com", password: "secret"},
      phones: ["202-555-0188"],
      metadata: [contact: "admin@example.com"]
    }

    assert {:ok, result} =
             Obscura.Structured.redact(input,
               entities: [:email, :phone],
               field_policies: %{password: :drop}
             )

    assert result.data.user == %{email: "[EMAIL]"}
    assert result.data.phones == ["[PHONE]"]
    assert result.data.metadata == [contact: "[EMAIL]"]
    assert Enum.any?(result.items, &(&1.path == [:user, :email]))
    assert Enum.any?(result.items, &(&1.path == [:phones, 0]))
    assert Enum.any?(result.items, &(&1.path == [:metadata, :contact]))
  end

  test "nested strings honor the same context options as standalone text" do
    base = [entities: [:email], context: ["email"], score_threshold: 1.0]

    for {text, options, expected} <- [
          {"Emails: jane@example.org", [context_match: :substring], "Emails: [EMAIL]"},
          {"jane@example.org email", [context_suffix_count: 0], "jane@example.org email"},
          {"Email jane@example.org", [context_boost: 0.0, context_min_score: 1.0],
           "Email [EMAIL]"}
        ] do
      opts = base ++ options
      assert {:ok, %{text: ^expected}} = Obscura.redact(text, opts)
      assert {:ok, %{data: %{notes: [^expected]}}} = Obscura.redact(%{notes: [text]}, opts)
    end
  end

  test "structured analysis reports the same invalid context options as text" do
    for opts <- [[context_match: :invalid], [context_suffix_count: -1], [context_min_score: -1]] do
      assert {:error, reason} = Obscura.redact("example", opts)
      assert {:error, ^reason} = Obscura.Structured.analyze(["example"], opts)
    end
  end

  test "redacts derived structs and preserves opaque structs" do
    user = %User{
      email: "jane@example.com",
      password_hash: "hash",
      profile: %{phone: "202-555-0188"}
    }

    assert {:ok, result} = Obscura.redact(user, entities: [:email, :phone])

    assert %User{} = result.data
    assert result.data.email == "[EMAIL]"
    assert result.data.password_hash == nil
    assert result.data.profile.phone == "[PHONE]"

    today = ~D[2026-06-06]
    assert {:ok, date_result} = Obscura.Structured.redact(today, traverse_structs: true)
    assert date_result.data == today
  end
end
