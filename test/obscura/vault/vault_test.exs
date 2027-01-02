defmodule Obscura.VaultTest do
  use ExUnit.Case, async: true

  alias Obscura.Internal.ResultText
  alias Obscura.Vault
  alias Obscura.Vault.ETS
  alias Obscura.Vault.Memory

  test "vault entries retain only the pseudonymized value from a larger document" do
    value = String.duplicate("café", 32)
    source = value <> String.duplicate("x", 65_536)
    span = %{entity: :person, byte_start: 0, byte_end: byte_size(value)}

    for backend <- [Memory, ETS] do
      {:ok, vault} = backend.start_link()
      operators = %{person: %{type: :pseudonymize, vault: vault}}
      assert {:ok, %{items: [item]}} = Obscura.anonymize(source, [span], operators: operators)
      assert {:ok, entry} = Vault.lookup_token(vault, item.replacement)
      assert entry.value == value
      refute ResultText.borrowed?(entry.value)
      assert {:ok, same} = Vault.get_or_create(vault, :person, value)
      assert same == item.replacement
    end
  end

  describe "memory vault" do
    test "creates, reuses, looks up, and clears tokens" do
      assert {:ok, vault} = Memory.start_link()

      assert Vault.get_or_create(vault, :email, "jane@example.com") == {:ok, "<<EMAIL_001>>"}
      assert Vault.get_or_create(vault, :email, "jane@example.com") == {:ok, "<<EMAIL_001>>"}
      assert Vault.get_or_create(vault, :phone, "202-555-0188") == {:ok, "<<PHONE_001>>"}

      assert {:ok, entry} = Vault.lookup_token(vault, "<<EMAIL_001>>")
      assert entry.entity == :email
      assert entry.value == "jane@example.com"

      assert {:ok, same_entry} = Vault.lookup_value(vault, :email, "jane@example.com")
      assert same_entry.token == "<<EMAIL_001>>"

      assert :ok = Vault.clear(vault)
      assert {:error, {:token_not_found, _shape}} = Vault.lookup_token(vault, "<<EMAIL_001>>")
    end

    test "isolates independent sessions" do
      assert {:ok, vault_a} = Memory.start_link()
      assert {:ok, vault_b} = Memory.start_link()

      assert Vault.get_or_create(vault_a, :email, "jane@example.com") == {:ok, "<<EMAIL_001>>"}
      assert {:error, {:token_not_found, _shape}} = Vault.lookup_token(vault_b, "<<EMAIL_001>>")
      assert :ok = Vault.clear(vault_a)
      assert Vault.get_or_create(vault_b, :email, "jane@example.com") == {:ok, "<<EMAIL_001>>"}
    end
  end

  describe "ets vault" do
    test "creates, reuses, looks up, and clears tokens" do
      assert {:ok, vault} = ETS.start_link()

      assert Vault.get_or_create(vault, :email, "jane@example.com") == {:ok, "<<EMAIL_001>>"}
      assert Vault.get_or_create(vault, :email, "jane@example.com") == {:ok, "<<EMAIL_001>>"}

      assert {:ok, entry} = Vault.lookup_token(vault, "<<EMAIL_001>>")
      assert entry.value == "jane@example.com"

      assert :ok = Vault.clear(vault)
      assert {:error, {:token_not_found, _shape}} = Vault.lookup_token(vault, "<<EMAIL_001>>")
    end

    test "isolates independent sessions when legacy table labels are supplied" do
      assert {:ok, vault_a} = ETS.start_link(table: :obscura_test_vault_a)
      assert {:ok, vault_b} = ETS.start_link(table: :obscura_test_vault_b)

      assert Vault.get_or_create(vault_a, :email, "jane@example.com") == {:ok, "<<EMAIL_001>>"}
      assert {:error, {:token_not_found, _shape}} = Vault.lookup_token(vault_b, "<<EMAIL_001>>")
    end
  end

  test "rehydration resolves the same token in the selected session and respects clearing" do
    for backend <- [Memory, ETS] do
      {:ok, first} = backend.start_link()
      {:ok, second} = backend.start_link()
      {:ok, token} = Vault.get_or_create(first, :email, "one@example.org")
      assert {:ok, ^token} = Vault.get_or_create(second, :email, "two@example.org")
      text = "Contact " <> token

      assert {:ok, "Contact one@example.org"} = Vault.rehydrate(first, text)
      assert :ok = Vault.clear(first)
      assert {:ok, ^text} = Vault.rehydrate(first, text)
      assert {:error, {:token_not_found, _}} = Vault.rehydrate(first, text, unknown: :error)
      assert {:ok, "Contact two@example.org"} = Vault.rehydrate(second, text, unknown: :error)
    end
  end

  test "a stopped vault fails safely without echoing values or silently clearing state" do
    {:ok, vault} = Memory.start_link()
    email = "private@example.org"
    {:ok, token} = Vault.get_or_create(vault, :email, email)
    GenServer.stop(vault)

    error = {:error, {:vault_unavailable, :noproc}}
    assert Vault.get_or_create(vault, :email, email) == error
    assert Vault.lookup_value(vault, :email, email) == error
    assert Vault.rehydrate(vault, token, unknown: :error) == error
    assert Vault.clear(vault) == error
    assert Vault.info(vault) == error

    assert {:error, %{operator: :pseudonymize, reason: :vault_unavailable}} =
             Obscura.redact(email,
               entities: [:email],
               operators: %{email: %{type: :pseudonymize, vault: vault}}
             )
  end

  test "inspect for entries omits raw values" do
    assert {:ok, vault} = Memory.start_link()
    assert {:ok, _token} = Vault.get_or_create(vault, :email, "jane@example.com")
    assert {:ok, entry} = Vault.lookup_token(vault, "<<EMAIL_001>>")

    inspected = inspect(entry)
    refute inspected =~ "jane@example.com"
    refute inspected =~ "<<EMAIL_001>>"
    assert inspected =~ "token: :redacted"
  end
end
