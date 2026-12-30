# Replacing values with tokens

Use a token when a later step needs the original value. Repeated values of
the same type share a token within one vault. Use a [fixed replacement](operators.md)
if you never need the original.

```elixir
iex> {:ok, vault} = Obscura.Vault.Memory.start_link()
iex> operators = %{email: %{type: :pseudonymize}}
iex> {:ok, result} = Obscura.redact("Email jane@example.com", operators: operators, vault: vault)
iex> result.text
"Email <<EMAIL_001>>"
iex> Obscura.rehydrate(result.text, vault: vault)
{:ok, "Email jane@example.com"}
iex> GenServer.stop(vault)
:ok
```

The [vault](vaults.md) holds the originals in memory. Tokens are reversible
and reveal repeated values. Restrict access and stop the vault when the
session ends, including when a request fails. For unknown tokens and
missing vaults, see [restoring tokens](rehydration.md).

## Token Format

Default tokens are ASCII and entity-scoped:

```text
<<EMAIL_001>>
<<PHONE_001>>
<<CREDIT_CARD_001>>
```

Token formatting supports options such as `:token_prefix`, `:token_suffix`, `:token_separator`, `:token_width`, and `:token_case`.

The vault and token options are validated before any replacement starts.
Missing or unavailable vaults and malformed token options return
`{:error, %Obscura.Anonymizer.Error{}}` without including the source value.

## Structured Data

Use the same operator on a nested map. Pass `result.data` to restore it.

```elixir
iex> {:ok, vault} = Obscura.Vault.Memory.start_link()
iex> opts = [operators: %{email: %{type: :pseudonymize}}, vault: vault]
iex> {:ok, result} = Obscura.redact(%{email: "jane@example.com"}, opts)
iex> result.data
%{email: "<<EMAIL_001>>"}
iex> Obscura.rehydrate(result.data, vault: vault)
{:ok, %{email: "jane@example.com"}}
iex> GenServer.stop(vault)
:ok
```
