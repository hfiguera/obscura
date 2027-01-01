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

  test "the protocol keeps a caller's path and byte offsets for each match in a string" do
    prefix = "Zoë 📬 "
    first = "one@example.com"
    second = "two@example.com"
    path = [:messages, 2, "body"]

    assert {:ok, "Zoë 📬 [EMAIL] and [EMAIL]", [a, b]} =
             Obscura.Redactable.redact(prefix <> first <> " and " <> second,
               path: path,
               entities: [:email]
             )

    assert a.path == path
    assert b.path == path
    assert a.source_byte_start == byte_size(prefix)
    assert a.source_byte_end == byte_size(prefix <> first)
    assert b.source_byte_start == byte_size(prefix <> first <> " and ")
    assert b.source_byte_end == b.source_byte_start + byte_size(second)
  end

  test "direct map and list protocol calls preserve field policies and indexed paths" do
    row = %{password: "sensitive", contact: "user@example.org"}
    opts = [entities: [:email], field_policies: %{password: :drop}]

    assert {:ok, %{contact: "[EMAIL]"} = data, items} = Obscura.Redactable.redact(row, opts)
    refute Map.has_key?(data, :password)
    assert Enum.any?(items, &(&1.path == [:contact] and &1.entity == :email))

    assert {:ok, [nil, ^data], nested} = Obscura.Redactable.redact([nil, row], opts)
    assert nested == Enum.map(items, &%{&1 | path: [1 | &1.path]})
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
