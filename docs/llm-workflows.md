# Redacting LLM messages

Replace sensitive values before sending a conversation to a model. Keep the
vault in your application so you can restore tokens in a reply for the
intended recipient. These helpers make no provider calls.

By default, only user messages are processed. System messages, other roles
and extra fields can still contain sensitive data. Check them separately
before sending anything.

```elixir
iex> messages = [%{role: "user", content: "Email jane@example.com"}]
iex> {:ok, outgoing, vault} = Obscura.LLM.redact_messages(messages, vault: :memory, entities: [:email])
iex> outgoing
[%{role: "user", content: "Email <<EMAIL_001>>"}]
iex> reply = "I will contact <<EMAIL_001>>."
iex> Obscura.LLM.rehydrate_response(reply, vault: vault)
{:ok, "I will contact jane@example.com."}
iex> GenServer.stop(vault)
:ok
```

Message maps can use atom or string keys. In this example only email
addresses are eligible. Choose the entities and roles your application
needs. Treat the output as sensitive even after redaction.

## Keep conversations separate

Use one [vault](vaults.md) per session. Anyone who can resolve tokens can
recover original values, including tokens that a model invents or repeats.
Check the recipient before restoring values. Never send the vault to the
provider or log the original messages.

For responses that arrive in chunks, see [streaming rehydration](streaming-rehydration.md).
