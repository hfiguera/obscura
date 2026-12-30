# Redacting maps, lists and structs

Use `Obscura.redact/2` directly on a nested value. Read the redacted copy
from `result.data`. A field policy can remove a known secret even if its
contents match no detection rule.

## Maps and Lists

```elixir
input = %{
  user: %{email: "jane@example.com", password: "secret"},
  phones: ["202-555-0188"]
}

{:ok, result} =
  Obscura.redact(input,
    entities: [:email, :phone],
    field_policies: %{password: :drop}
  )

result.data
#=> %{user: %{email: "[EMAIL]"}, phones: ["[PHONE]"]}
```

In this checkout, misspelling `field_policies:` as `field_policy:` returns
`{:error, %Obscura.ConfigurationError{code: :unknown_option}}`. Check the
suggested option and fix the caller. Field names themselves belong to your
data schema. Test that each policy matches the expected key and key type.

Read `result.items` to locate changes. Each item includes the path, entity,
operator and byte offsets relative to its own string.

Each scanned string uses the same [context options](context-enhancement.md)
as standalone text. Context words must appear in that string. A map key
or a neighboring list item cannot supply context for a match.

## Tuples

Tuples pass through unchanged. Convert them before redaction if their
elements can contain personal data.

```elixir
iex> contact = {"jane@example.com", "office"}
iex> {:ok, result} = Obscura.redact(%{contact: Tuple.to_list(contact)})
iex> result.data
%{contact: ["[EMAIL]", "office"]}
```

## Input limits

Structured traversal validates UTF-8 string leaves, option shapes, field
policies, and recursion depth. Improper lists and inputs exceeding `max_depth`
return an error. The default `max_depth` is 20. It limits nesting, so set
separate limits on input bytes and collection size for untrusted data.

Redaction and token restoration preserve list order and duplicate keyword
keys. For a fixed depth, list assembly takes linear work in the number of
entries and reported items. Each string still incurs detection or token
lookup costs. The returned structure and item paths also need memory.
Maps follow Elixir's enumeration order, which can vary between runs.

## Field Policies

Pass `field_policies:` as a map or a keyword list with unique keys. Keys
match exactly, so `:pin` and `"pin"` are distinct. Policies apply to maps,
keyword lists and traversed structs. Obscura replaces common sensitive
keys such as `:password`, `:token` and `:api_key` by default.

| Policy | Behavior |
| --- | --- |
| `:drop` | Remove the entry or reset a preserved struct field to its declared default. |
| `:keep` | Return the entire value unchanged, skipping all nested policies. |
| `{:replace, text}` | Replace a value of any type with a fixed UTF-8 string. |
| `{:operator, config}` | Apply an [operator](operators.md) to the whole string using the call's vault and token options. |
| `{:entity, entity}` | Scan a string for the specified entity atom. Unmatched text remains visible. |
| `:traverse` | Recurse into the value and scan string leaves. |

Use `:drop` or a fixed replacement for values that may be numbers,
`nil` or containers. Applying an operator or entity policy to those types
returns an error. Obscura also rejects unknown policies, duplicate policy
keys and invalid operator configurations, even for absent fields.

```elixir
iex> input = %{pin: 1234, status: :drop}
iex> {:ok, result} = Obscura.redact(input, field_policies: %{pin: {:replace, "hidden"}})
iex> result.data
%{pin: "hidden", status: :drop}
```

## Structs

Opaque structs such as `Date`, `Time`, `DateTime`, `URI`, `Regex`, `MapSet`, and `Range` are preserved.

Application structs can opt in with `@derive`:

```elixir
defmodule User do
  @derive {Obscura.Redactable,
           fields: [
             email: {:entity, :email},
             password_hash: :drop,
             profile: :traverse
           ]}
  defstruct [:email, :password_hash, :profile]
end
```

Each derived struct applies its own declared policies to its immediate
fields. These take precedence over `field_policies:` on the same field.
Call-level policies still apply to other fields and nested maps.
Redaction rules such as `pin: :drop` also protect repeated keys in
descendants that have no policy for that key. A derived `:keep` or
`:traverse` applies only to the declaring struct's field. It cannot disable
default protection for a same-named key inside another field.

For example, if `profile` contains a derived struct that declares
`pin: :drop`, redacting `%{users: [user]}` resets that PIN and records
the path `[:users, 0, :profile, :pin]`. Nested structs share the original
`max_depth` limit. Custom protocol implementations receive the current
path in `opts[:path]`.

Use `traverse_structs: true` to traverse non-derived structs and
`preserve_structs: false` to convert traversed structs to maps.

## Dry Run

`Obscura.Structured.analyze/2` runs traversal with `dry_run: true` and returns only structured items. This is useful for audits where the original data must remain unchanged.

Default `Inspect` implementations hide result data, item paths, replacements,
and metadata. Explicit `result.data` and item fields remain sensitive. Dry-run
mode does not shorten the lifetime of the original input or analyzer result
values.
