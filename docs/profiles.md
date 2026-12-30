# Choosing a profile

Start with the text you need to protect. If you know a field always holds a
secret, use a [field policy](structured-redaction.md#field-policies) to drop
or replace it. Use detection for sensitive values mixed into other text.

| What does your input look like? | Start with | What to expect |
| --- | --- | --- |
| Identifiers, forms, dates and labeled addresses | `:fast` (default) | Local rules, no setup |
| English prose with names and places | [`:efficient`](efficient.md) | One native CPU model |
| Prose with people, places and organizations | [`:balanced`](hybrid-setup.md) | One local model |
| Prose where missing a location is costly | [`:accurate`](hybrid-setup.md) | A second model for location recovery, with higher memory and latency |

## Try the rules

Omitting `profile:` is equivalent to passing `profile: :fast`. The same
rules apply to strings, batches and nested values. No model is required.

```elixir
iex> text = "My name is Maya Chen and my email is maya@example.org."
iex> {:ok, result} = Obscura.redact(text)
iex> result.text
"My name is [REDACTED] and my email is [EMAIL]."
iex> {:ok, limited} = Obscura.redact(text, entities: [:email])
iex> limited.text
"My name is Maya Chen and my email is [EMAIL]."
```

## Supported entities

All four stable profiles support these types.

| Group | Values for `entities:` |
| --- | --- |
| Identifiers | `:email`, `:phone`, `:credit_card`, `:us_ssn`, `:iban`, `:ip_address`, `:url`, `:domain` |
| Contextual entities | `:date_time`, `:street_address`, `:title`, `:person`, `:location`, `:organization` |

Use `entities: [:email, :phone]` to limit detection to those types. Leaving
out `entities:` enables the selected profile's usual set. Selecting a type
doesn't add a model or enable rules absent from your profile.

When upgrading from the former identifier-only default, remove the old
profile setting. To keep the same eight entity types, pass the identifiers
listed above. The phone rules can still recognize additional local formats
and include extensions. Check any callbacks that depend on exact spans.

A label describes what a match means. It doesn't promise every instance
will be found. For example, `:fast` can recognize “by North Ridge
Bank” from the byline and business suffix. It can miss the same company
in ordinary prose. Efficient adds a model for people and places only.
Balanced and Accurate also use a model for organizations.
See [recognition rules and examples](recognizers.md) for details.

## Before choosing a model

1. Check the [asset terms](model-asset-licensing.md). Commercial use of the
   primary model in Balanced and Accurate requires LDC for-profit membership.
2. Follow the setup guide in the table. Prepare a runtime at startup and
   reuse it. No built-in profile downloads weights during detection.
3. Compare missed values and unnecessary replacements on representative
   examples. Measure latency and memory on your hardware. The
   [benchmark results](benchmark-status.md) describe specific datasets.

The four named profiles above have [stable contracts](public-api-stability.md).
[Experimental profiles](experimental.md) are available for evaluation
and may change independently.
