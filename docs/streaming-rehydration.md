# Restoring tokens in a stream

A token can span two response chunks. Keep the state returned by each
`feed/2` call and emit only the ready text. Call `flush/1` once at the end
to release the last buffered fragment.

```elixir
iex> {:ok, vault} = Obscura.Vault.Memory.start_link()
iex> {:ok, "<<EMAIL_001>>"} = Obscura.Vault.get_or_create(vault, :email, "jane@example.com")
iex> {:ok, stream} = Obscura.Stream.Rehydrator.new(vault: vault)
iex> {:ok, first, stream} = Obscura.Stream.Rehydrator.feed(stream, "Hello <<EMA")
iex> first
"Hello "
iex> {:ok, second, stream} = Obscura.Stream.Rehydrator.feed(stream, "IL_001>>")
iex> {:ok, rest} = Obscura.Stream.Rehydrator.flush(stream)
iex> first <> second <> rest
"Hello jane@example.com"
iex> GenServer.stop(vault)
:ok
```

Use a separate stream state for each response and the [vault](vaults.md)
for its session. The stream starts no processes. Unknown tokens pass
through by default. Set `unknown: :error` to fail on an unknown token.
