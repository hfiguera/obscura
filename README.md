# Obscura

Detect and redact personal information in Elixir strings, maps and lists.
Obscura runs locally. You can start without a model, an API key or a network
connection at runtime.

```elixir
iex> {:ok, result} = Obscura.redact("Contact jane@example.com or call 202-555-0188")
iex> result.text
"Contact [EMAIL] or call [PHONE]"
```

## Installation

This guide targets **0.5.0**. Until it is published, use `~> 0.4.0`
with the [0.4.0 guide](https://hexdocs.pm/obscura/0.4.0/Obscura.html).
For 0.5.0, add this dependency to your project's `mix.exs` (Elixir 1.17 or later).

```elixir
defp deps do
  [
    {:obscura, "~> 0.5.0"}
  ]
end
```

Run these commands from your project directory, then try the example above
in IEx.

```sh
mix deps.get
iex -S mix
```

Review the [upgrade checklist](RELEASE_NOTES.md#upgrade-checklist) before
switching. Check shared option lists and scripts that run evaluation commands.

## Redact a map

Use a field policy when you know where a secret lives. Here Obscura removes
the password field and scans the remaining strings for email addresses.

```elixir
iex> input = %{password: "secret", notes: ["Email jane@example.com"]}
iex> {:ok, result} = Obscura.redact(input, entities: [:email], field_policies: %{password: :drop})
iex> result.data
%{notes: ["Email [EMAIL]"]}
```

In 0.5.0, unknown and duplicate options return an error.
A typo such as `field_policy:` fails before redaction starts.
See [strict option validation](RELEASE_NOTES.md#strict-option-validation)
before upgrading from 0.4.0.

Read `result.text` for strings and `result.data` for structured input.
Tuples are left unchanged. Convert sensitive tuples to lists or maps first.
See [structured redaction](docs/structured-redaction.md) for struct support.

## Inspect matches

Use `Obscura.analyze/2` when you need the type and position of each match.
Positions are UTF-8 byte offsets. The end is exclusive.

```elixir
iex> {:ok, [match]} = Obscura.analyze("Contact jane@example.com", include_text: false)
iex> {match.entity, match.start, match.end}
{:email, 8, 24}
```

To customize replacements, pass `operators:` to `redact/2`. If you already
have matches, use `Obscura.anonymize/3` with the original string and the
complete results. See [replacement options](docs/operators.md).

## Choose a profile

Obscura uses `:fast` by default. It detects common identifiers and uses
surrounding words to recognize names, dates, addresses and other details.
It needs no model. To limit detection, pass an explicit list such as
`entities: [:email, :phone]`.

| Profile | Choose it when you need | Setup |
| --- | --- | --- |
| `:fast` (default) | Rule-based detection | None |
| `:efficient` | English names and locations on CPU | [Native executable and model](docs/efficient.md) |
| `:balanced` | Names, locations and organizations in prose | [One local model](docs/hybrid-setup.md) |
| `:accurate` | A second check for missed locations | [Two local models](docs/hybrid-setup.md) |

Prepare model profiles once and reuse the runtime. Detection and redaction
never download models. Review the [model terms](docs/model-asset-licensing.md)
before choosing a profile. Commercial use of the primary model in
`:balanced` and `:accurate` requires LDC for-profit membership.

[Compare profiles and setup requirements](docs/profiles.md)

## Common tasks

- [Protect Logger metadata and Phoenix requests](docs/logger-and-plug.md)
- [Replace sensitive values with reversible tokens](docs/pseudonymization.md)
- [Send redacted messages to an LLM](docs/llm-workflows.md)
- [Redact a file from the command line](docs/cli.md)
- [Recognize your own identifiers](docs/recognizers.md#inline-patterns)

## Before you ship

Detection can miss values. Test representative inputs and handle
`{:error, reason}` without forwarding the original data. Keep raw inputs,
results and vaults out of logs. Even with `include_text: false`, metadata
can contain personal information. Review the
[known limitations](docs/known-limitations.md) and
[security guidance](docs/security-threat-model.md).

[HexDocs](https://hexdocs.pm/obscura) ·
[Contributing](https://github.com/hfiguera/obscura/blob/main/CONTRIBUTING.md) ·
[Report a vulnerability privately](https://github.com/hfiguera/obscura/security/advisories/new) ·
[MIT license](https://github.com/hfiguera/obscura/blob/main/LICENSE)
