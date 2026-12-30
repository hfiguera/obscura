# Restoring tokens

Use `Obscura.rehydrate/2` to look up tokens in the same vault that
[created them](pseudonymization.md). Only restore values when the recipient
is allowed to see the originals.

```elixir
iex> {:ok, vault} = Obscura.Vault.Memory.start_link()
iex> {:ok, token} = Obscura.Vault.get_or_create(vault, :email, "jane@example.com")
iex> Obscura.rehydrate(%{message: "Email " <> token}, vault: vault)
{:ok, %{message: "Email jane@example.com"}}
iex> Obscura.rehydrate("Email <<EMAIL_999>>", vault: vault)
{:ok, "Email <<EMAIL_999>>"}
iex> GenServer.stop(vault)
:ok
```

Unknown tokens are preserved by default. Pass `unknown: :error` to stop
when a token cannot be resolved. Calling without a vault returns
`{:error, :missing_vault}`.

You can restore values in strings, maps, lists, keyword lists and
traversed structs. Restoration processes lists from left to right and keeps
duplicate keyword entries in their original order. With `unknown: :error`,
the first unresolved token stops traversal. For split tokens, use
[streaming rehydration](streaming-rehydration.md).
