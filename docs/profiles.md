# Choosing a profile

Start with the text you need to protect. If you know a field always holds a
secret, use a [field policy](structured-redaction.md#field-policies) to drop
or replace it. Use detection for sensitive values mixed into other text.

| What does your input look like? | Start with | What to expect |
| --- | --- | --- |
| Contact details and identifiers | No profile needed | Built-in rules, no setup |
| Forms, dates and labeled addresses | `:fast` | More rules that use surrounding words |
| English prose with names and places | [`:efficient`](efficient.md) | One native CPU model |
| Prose with people, places and organizations | [`:balanced`](hybrid-setup.md) | One local model |
| Prose where missing a location is costly | [`:accurate`](hybrid-setup.md) | A second model for location recovery, with higher memory and latency |

## Try the rules

Omitting `profile:` selects `:regex_only` for compatibility.
Choose `:fast` explicitly for the broader rules. Neither needs a model.

```elixir
iex> {:ok, result} = Obscura.redact("Contact jane@example.com", profile: :fast)
iex> result.text
"Contact [EMAIL]"
```

## Supported entities

| Scope | Values for `entities:` |
| --- | --- |
| Default and all four stable profiles | `:email`, `:phone`, `:credit_card`, `:us_ssn`, `:iban`, `:ip_address`, `:url`, `:domain` |
| Additional rules in the four stable profiles on main | `:date_time`, `:street_address`, `:title`, `:person`, `:location`, `:organization` |

Use `entities: [:email, :phone]` to limit detection to those types. Leaving
out `entities:` enables the selected profile's usual set. Selecting a type
doesn't add a model or enable rules absent from your profile.

A label describes what a match means. It doesn't promise every instance
will be found. For example, on main, `:fast` can recognize “by North Ridge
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
