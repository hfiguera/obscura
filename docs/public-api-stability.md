# Public API Stability

This document describes the Obscura `0.5.x` baseline. The machine-readable
baseline is `priv/obscura/public_api.exs`. Contract tests verify that its functions,
struct fields, behaviours, profiles, operators, and error codes remain
available.

Elixir makes every exported function callable, but callability does not make a
module public API. Obscura supports only modules classified as stable or
experimental in the baseline. All other application modules are internal.
ExDoc filters internal modules from the published reference.

## Stability Classes

| Class | Compatibility promise |
| --- | --- |
| Stable | Protected by the `0.5.x` compatibility policy and contract tests |
| Experimental | Documented for evaluation, but signatures, options, structs, and behavior may change |
| Internal | Not supported for direct caller use and may change without notice |
| Deprecated | Still supported during the documented transition period |

There are currently no deprecated APIs. The stable product profiles are
`:fast`, `:efficient`, `:balanced`, and `:accurate`.

## Stable Module Inventory

The following table lists stable caller entry points. Functions not listed in
the machine-readable baseline remain internal even when their module is stable.
Default-argument functions are listed at every exported arity.

| Area | Stable modules and entry points |
| --- | --- |
| Primary API | `Obscura.analyze/1,2`, `analyze_many/1,2`, `anonymize/2,3`, `redact/1,2`, `rehydrate/1,2` |
| Analyzer facade | `Obscura.Analyzer.analyze/1,2`, `analyze_many/1,2` |
| Analyzer results | `Obscura.Analyzer.Result`, `Obscura.Analyzer.Explanation` |
| Anonymization | `Obscura.Anonymizer.anonymize/2,3`, `validate_options/1`; result, item, and error structs |
| Profiles | `Obscura.Profile` query, preflight, validation, description, and preparation functions; `Obscura.Profile.Runtime` values |
| Configuration errors | `Obscura.ConfigurationError` fields and `message/1` |
| Diagnostics | `Obscura.Diagnostic` codes, constructors, normalization, formatting, map conversion, and remediation |
| Recognizer extension | `Obscura.Recognizer` callbacks and `Obscura.Recognizer.PatternDefinition.new!/1` |
| Operators | `Obscura.Operator.Custom` callback and `Obscura.Operator.Hash.verify/2` |
| Structured data | `Obscura.Structured.analyze/1,2`, `redact/1,2`; structured result and item structs |
| Protocol | `Obscura.Redactable.redact/2` and the documented derive contract |
| Logging and Plug | `Obscura.Logger` helpers, `Obscura.Phoenix.Plug` callbacks, and `Obscura.Phoenix.Logger` startup and child-spec functions |
| LLM workflows | All `Obscura.LLM` redaction and rehydration functions |
| Streaming | `Obscura.Stream.Rehydrator.new/1`, `feed/2`, and `flush/1` |
| Vaults | `Obscura.Vault`; `Obscura.Vault.Memory` and `ETS` startup/child specs; `Obscura.Vault.Backend`; `Obscura.Vault.Entry` |
| Rehydration | `Obscura.Rehydrator` and `Obscura.Rehydrator.Structured` |
| Language | `Obscura.Language` and the `c:Obscura.Language.Detector.detect/2` callback |
| Capabilities | Capability loading and profile/asset lookup functions in `Obscura.Capabilities` |

Stable Mix commands are:

- `mix obscura.detect`;
- `mix obscura.efficient.install`;
- `mix obscura.docs.verify`;
- `mix obscura.redact`;
- `mix obscura.profile.check`;
- `mix obscura.profile.prepare`.

The Hex package also includes the experimental `obscura.spacy.build`,
`obscura.privacy_filter.checkpoint` and `obscura.privacy_filter.setup`
commands. Evaluation, fixtures, NER smoke tests and operational benchmarks
are [repository commands](cli.md#repository-commands). Run them from a
source checkout under `dev` or `test`.

## Experimental Module Inventory

The following entry points are intentionally outside the `0.5.x` compatibility
promise:

- `Obscura.Tiktoken` and `Obscura.Tiktoken.Encoding`;
- `Obscura.NLP.Artifacts`, `Obscura.NLP.Engine`, and the Bumblebee engine;
- low-level `Obscura.Recognizer.NER`, fake serving, and serving construction;
- `Obscura.Recognizer.GLiNER` and its Ortex adapter;
- the optional `ex_phone_number` validator adapter;
- native Privacy Filter recognition, serving, checkpoint validation, and setup.

## Stable Profile Contracts

The `:balanced` and `:accurate` names, requirements, behavior, and preparation
contracts are stable under the `0.5.x` compatibility promise. Their optional
third-party model assets are not bundled or licensed by Obscura; stable API
classification is not a grant of checkpoint rights. In direct correspondence
on 2026-07-22, LDC confirmed that commercial use of
`tner/roberta-large-ontonotes5` requires an LDC for-profit membership. See
[model terms](model-asset-licensing.md).

The `:efficient` contract and asset upgrade policy are defined in
[the efficient guide](efficient.md). The legacy `:spacy_cpu` alias keeps its
original experimental span policy.

## Experimental Profile Contracts

`:hybrid_gliner_urchade`, `:openmed_pii`, and `:spacy_cpu` remain experimental.
`:hybrid_gliner_urchade` is the public
CPU-only alternative with a clearer provenance chain, but lower measured
accuracy. `:openmed_pii` has specialist evidence but unresolved precision, licensing,
tail-latency, and retained-memory concerns.

All `Obscura.Eval.*`, `Obscura.Fixtures.*`, engine, registry, routing,
normalization, validator, model-math, and Mix-task implementation modules not
listed above are internal. Their exported functions are not supported caller
contracts.

## Function And Return Contracts

Stable functions preserve:

- their module, name, and arity;
- documented accepted input categories;
- the outer success/error tuple shape;
- documented stable result and error structs;
- byte-offset semantics for detection and anonymization;
- input-order preservation for batch APIs;
- the rule that ordinary analysis does not prepare or download models.

Adding a new function or accepting additional inputs is compatible. Tightening
an accepted stable input, changing `{:ok, value}` into another outer shape, or
replacing a documented error struct is breaking.

Configuration failures at caller boundaries return error tuples. Functions
whose established Elixir convention is construction-time failure, such as
`PatternDefinition.new!/1`, retain their explicit bang semantics.

## Struct Contracts

The baseline records stable fields for:

- configuration error, analyzer result and explanation;
- anonymizer result, item, and error;
- structured result and item;
- profile descriptor and prepared runtime;
- diagnostic;
- vault entry.

Removing or renaming a stable field, changing its documented meaning, or
changing its fundamental type is breaking. Adding a field is compatible.
Callers must pattern-match only fields they consume and must not compare
`Map.from_struct/1` output for exact key equality.

In 0.3.0, `Obscura.Analyzer.Result.coverage` carries a list of additional
byte ranges requiring irreversible replacement. Pass it through unchanged
with the rest of each result. The internal representation of a range is
private. Coverage grants no additional access to callbacks or vaults.

`Obscura.Profile.Runtime` and `Obscura.Stream.Rehydrator` are state-carrying
values. Callers may pass them back to documented functions but must not mutate
their implementation fields. Runtime resource and backend metadata contents
are informative and additive, not stable schemas.

All `metadata` maps are additive extension points. Their presence is stable;
individual keys are stable only when explicitly documented elsewhere.

## Error Contracts

`Obscura.Anonymizer.Error` guarantees these fields:

- `code`;
- `operator`;
- `field`;
- `reason`;
- `metadata`.

Its stable codes are recorded in the baseline. New codes may be added.
Existing codes will not be removed or repurposed in `0.5.x`.

`Obscura.Diagnostic` similarly guarantees its documented fields and the codes
returned by `Obscura.Diagnostic.codes/0`. Diagnostic `code`, component/profile
identifiers, and the sanitized `to_map/1` shape are machine-readable.

Human-readable exception messages, diagnostic messages, remediation wording,
inspection formatting, nested causes, and metadata ordering are not stable.
Applications must branch on codes and fields, never rendered text.

Errors, diagnostics, telemetry, and reports must not contain source PII,
replacement values, callback exception messages, credentials, or salts.
Stable text boundaries reject invalid UTF-8 with controlled error tuples.
Default inspection of raw-bearing result/state structs is deliberately
value-safe; explicit fields and caller-requested serialization retain their
documented data.

## Profile Contracts

The stable profile names are:

| Profile | Stable intent | Optional requirements |
| --- | --- | --- |
| `:fast` | Dependency-light structured PII detection | Optional phone parser |
| `:efficient` | Bounded CPU person/location NER | Versioned native executable, spaCy assets, platform math/regex libraries |
| `:balanced` | Practical deterministic plus general-NER profile | Nx, Bumblebee, backend, pinned TNER assets |
| `:accurate` | Highest measured general accuracy with conditional location recovery | Nx, Bumblebee, backend, two pinned model/tokenizer pairs |

The names, classification, dependency/asset reporting, explicit preparation,
and no-implicit-download rule are stable. Downloads require
`allow_download: true`; cache-only behavior is the default and `offline: true`
forbids network access. Preparation returns a reusable runtime or a structured
diagnostic and supports bounded timeouts and safe progress events.

Explicit options take precedence over the prepared runtime's settings,
then any environment values used for setup, then profile defaults.
Locked profile policies take priority over caller options. For example,
`:accurate` uses a missing-location trigger, a secondary location
threshold of `0.999` and no secondary context policy.

Benchmark values may change as new evidence is promoted. Changing a profile's intended
category, silently adding a network operation, or requiring new assets without
a release note is breaking.

`Obscura.Profile.Preparer` is the stable supervised ownership path. It prepares
once, retains the runtime, exposes readiness/failure, and supports waiting and
progress subscriptions. Subscriber message payloads and progress maps are
additive; applications should match only the documented event/status keys they
consume.

Model licenses are not granted by Obscura. Commercial use of
`tner/roberta-large-ontonotes5` requires LDC for-profit membership; OpenMed
still requires independent license review, as documented in
[known limitations](known-limitations.md).

The experimental product aliases are:

| Profile | Evaluation purpose | Why it is not stable |
| --- | --- | --- |
| `:hybrid_gliner_urchade` | CPU-only GLiNER alternative | Lower measured accuracy and exported local asset contract |
| `:openmed_pii` | Native OpenMed/Nemotron PII specialist | Low precision, high tail latency, unclear licensing, and inconclusive retained memory |

Their explicit-preparation and analyzer behavior may change without the stable
deprecation window. Applications must branch on
`Obscura.Profile.classification/1` rather than assuming every accepted alias is
stable.

## Operator Schemas

Every operator map requires an atom `:type`. Unknown operators and unknown
operator keys return `%Obscura.Anonymizer.Error{}` before any replacement.

| Type | Required keys | Optional keys and defaults |
| --- | --- | --- |
| `:replace` | `:type` | `value: "[REDACTED]"` |
| `:redact` | `:type` | none |
| `:mask` | `:type` | `char: "*"`, `keep_last: 0` |
| `:hash` | `:type` | `algorithm: :sha256`, `mode: :secure`; deterministic mode also requires `:salt` |
| `:pseudonymize` | `:type` | `vault: nil`, with a vault required from config or call options |
| `:custom` | `:type`, `:module` | `options: %{}` |

Changing a default, accepting a formerly invalid ambiguous value, changing the
versioned hash representation, or changing preflight-before-replacement
semantics is breaking.

## Behaviour Contracts

`Obscura.Recognizer` requires `name/0`, `supported_entities/0`, and
`analyze/2`. `entity/0` and `analyze_many/2` are optional. Recognizers return a
result list, `{:ok, result_list}`, or `{:error, reason}` using byte offsets.

`Obscura.Operator.Custom` requires `apply/3`. It receives source text, the safe
documented context, and its configured options. Valid results are
`{:ok, replacement}` and `{:ok, replacement, metadata}`. Callback failures,
raises, throws, exits, and malformed returns become sanitized errors.

`Obscura.Language.Detector` requires `detect/2`.

`Obscura.Vault.Backend` defines the GenServer startup and call callbacks used by
vault implementations.

Adding a new required callback or changing a callback arity or return shape is
breaking. Adding an optional callback is compatible.

## Stable Option Schemas

### Strict validation

Public entry points check the supplied keyword list before splitting or
merging options. Each key must belong to that operation and appear once.
This applies to empty batches and containers too. Repeated keys in input
data remain valid. Application-defined options inside a custom operator or
engine belong to the extension.

For the primary API, match on `{:error, %Obscura.ConfigurationError{}}`
for the following configuration failures.

| Code | Meaning |
| --- | --- |
| `:unknown_option` | The function does not accept this key. `suggestion` may name a similar supported key. |
| `:duplicate_option` | The key occurs more than once, even if both values are identical. |
| `:invalid_options` | A malformed keyword list cannot be read safely. |
| `:invalid_option` | An option has an invalid value, such as a non-boolean telemetry flag. |

The error contains only `code`, `option` and `suggestion` as application
fields. Use static atoms as option names. The validator excludes values and
never corrects a key for you. Existing errors for specific values, such as
`:invalid_score_threshold` and `Obscura.Anonymizer.Error`, still apply.

Profile checks and preparation return `Obscura.Diagnostic` with
`component: :profile_options` for rejected keys. `available?/2` returns
`false`. Plug initialization and raising constructors use `ArgumentError`.
Phoenix logger startup, vault startup and stream setup retain their existing
error formats. Invalid keys in supervisor child specs and diagnostic
constructors raise `ArgumentError`. See the [migration examples](../RELEASE_NOTES.md#strict-option-validation).

### Analyze

Core stable options and defaults are:

| Option | Type | Default |
| --- | --- | --- |
| `:profile` | stable alias, experimental alias, implementation atom, or prepared runtime | `:fast` |
| `:entities` | list of atoms | profile-supported entities |
| `:language` | supported atom/string | `:en` |
| `:score_threshold` | number from 0 through 1 | `0.0` |
| `:explain` | boolean | `false` |
| `:include_text` | boolean | `true` |
| `:built_ins` | boolean | `true` |
| `:recognizers` | recognizer modules/definitions | `[]` |
| `:deny_lists` | deny-list definitions | `[]` |
| `:allow_list` | allow-list definitions | `nil` |
| `:context` | list of strings | `[]` |
| `:context_window` | non-negative integer | `30` |
| `:context_prefix_count` / `:context_suffix_count` | non-negative integer | `5` |
| `:context_boost` | number from 0 through 1 | `0.15` |
| `:context_min_score` | number from 0 through 1 | `0.4` |
| `:context_match` | `:whole_word` or `:substring` | `:whole_word` |
| `:detect_language` | boolean | `false` |
| `:language_detector` | detector module or `nil` | `nil` |
| `:batch_size` | positive integer | `8` |
| `:recognizer_timeout` | timeout | `5_000` |
| `:parallel_recognizers` | boolean | `false` |
| `:phone_parser` / `:phone_validator` / `:phone_regions` | optional phone policy, including [`:hybrid`](recognizers.md#hybrid-mode) for Fast and Efficient | disabled / `[]` |
| `:telemetry` | boolean | `true` |

On all four stable profiles, per-call [custom recognizers](recognizers.md#custom-rules-with-stable-profiles)
extend the profile's detectors for the requested entities. New entity
types must be listed in `:entities`. Setting `built_ins: false` disables
automatic built-in rules. Explicitly adding `:default` to `:recognizers`
enables them again.

Low-level `:ner`, serving, NLP-engine, and model-routing options are
experimental. Stable prepared profiles are the supported application path.

### Anonymize And Redact

`anonymize/3` accepts `:operators` (default built-ins), `:conflict_strategy`,
`:merge_whitespace` (default `false`), `:vault`, token
formatting options, and `:telemetry`. `redact/2` combines analyzer and
anonymizer options. Deletions take precedence over masks, pseudonyms,
hashes and callbacks, including when a conflict policy selects a winner.
If splitting a span changes the winner, `[REDACTED]` covers any gaps
in the original winner's range.
Overlapping pseudonyms, callbacks and less restrictive masks cannot
override a hash, an entity-specific replacement or a stricter mask.
The default replacement also protects independent identifiers contained
in a broader span, such as an SSN inside a street address.
Nested pseudonyms use their configured vaults, including a vault inherited
from the default operator. A custom operator on an identifier inside a
pseudonymized span receives the complete identifier. The enclosing vault
receives only the surrounding text. A partial street address mask also
respects a custom operator on a separately detected following field.
When a nested location is ambiguous, a configured street address can
cause a fallback partial mask, callback or vault to be replaced with
a non-reversible placeholder for that location.
Unresolved overlaps between different vaults or different callback
configurations return `:overlapping_spans` before any writes or callbacks
for that string.
By default, groups using only `:replace` and `:redact` merge into one range.
See [conflict resolution](recognizers.md#conflict-resolution)
for explicit policies and the `:overlapping_spans` error.
Unknown operator keys are errors.

### Structured Data

Structured redaction accepts `:field_policies` (`%{}`), `:traverse_structs`
(`false`), `:preserve_structs` (`true`), `:max_depth` (`20`), and `:dry_run`
(`false`) plus analyzer/anonymizer options for string leaves.
Obscura validates [field policies](structured-redaction.md#field-policies)
before traversal. Malformed policies and non-string values passed to string-only
policies return an error. Each nested derived struct applies its own policies
and retains its full path in the returned items.

### Vault And Tokens

Vault token options are `:token_prefix` (`"<<"`), `:token_suffix` (`">>"`),
`:token_separator` (`"_"`), `:token_width` (`3`), `:token_case` (`:upper`),
and `:token_strategy` (`:sequential`). Use these on vault startup and
`get_or_create/4`. Lookup and clear accept only an empty options list.
String rehydration accepts token options, `:vault`, `:unknown` (`:keep` or
`:error`) and `:telemetry`. `Vault.rehydrate/3` takes the vault as its first
argument. Structured rehydration also accepts `:traverse_structs` and
`:preserve_structs`.

LLM redaction adds `:vault`, `:create_vault` (`false`), and `:roles`
(`[:user]`) and forwards supported string redaction options. Rehydrating
messages or a response accepts string rehydration options.

Streaming rehydration requires `:vault` and supports `:token_prefix`,
`:token_suffix`, `:max_token_length` (`128`), `:unknown` (`:keep`), and
`:telemetry` (`true`).

The Plug supports `:fields` (`[:params]`), `:mode` (`:assign_redacted`,
`:replace`, or `:disabled`), `:assign` (`:obscura_redacted`), and supported
redaction options. Supported fields are `:params` and `:req_headers`.
`init/1` validates and normalizes these integration options, removes duplicate
fields after their first occurrence, and raises `ArgumentError` for invalid
configuration before requests run. Other values are outside the stable schema.

`Obscura.Phoenix.Logger` supports `:assign` (atom, default
`:obscura_redacted`), `:name` (GenServer name, default
`Obscura.Phoenix.Logger`), and `:inspect_opts` (valid `Inspect.Opts` keyword
options, default `[limit: 50, printable_limit: 500]`). Unknown logger options
and invalid assign or inspection options fail startup with a structured
`{:invalid_option, option, reason}` value. Opaque parameter terms, including
structs and tuples, are logged as `[FILTERED]`. Character lists containing
high-confidence `:fast` profile PII are also filtered; ordinary integer arrays
remain available to the inspect policy. Atom and numeric scalar representations
are checked before inspection, including when used as map keys. Parameter graphs
exceeding 64 keys, 4 KiB of cumulative key text, 64 KiB of cumulative scalar
value text, 1,024 traversed values, 128 terms requiring PII analysis, or 64
decimal digits in one number also fail closed. Request-process Logger metadata
is excluded from these records. Standard HTTP methods are preserved, while
bounded custom methods must use valid HTTP token characters and are checked for
PII. Dynamic log-level callback failures are contained without exposing their
reason or detaching the handler. The logger applies Phoenix's configured
`:filter_parameters` policy and replaces binary parameter keys
containing high-confidence `:fast` profile PII before inspection. Bare domains
are excluded from key recognition because ordinary dotted field names are
ambiguous; applications can filter specific dotted keys through Phoenix's
policy. The request logger rejects startup while a corresponding Phoenix
default HTTP logger remains attached, including the endpoint-start logger that
can emit raw request paths.

`Obscura.Phoenix.SocketLogger` supports `:connect_params` (`:omit` by default,
or `{:redact, keyword()}`), `:name`, and `:inspect_opts`.
`Obscura.Phoenix.ChannelLogger` supports `:topic_patterns` and `:events`
(proper lists of bounded static strings), `:join_params` and
`:handle_in_params` (`:omit` by default, or `{:redact, keyword()}`), `:name`,
`:inspect_opts`, and `:correlation` (`:omit` by default, or
`{:socket_assign, atom(), :uuid}`). A configured correlation assign is emitted
as Logger metadata only for successful joins and handled events when its value
is a valid UUID string, allowing related channel events to be correlated.
Correlation assign names must be bounded static identifiers, cannot use
Logger-reserved metadata keys, and cannot contain high-confidence PII
recognized by the `:fast` profile. Phoenix join telemetry exposes the
pre-`join/3` socket, so an assign created by `join/3` is available to subsequent
handled events but not to that join record. This is log correlation metadata,
not distributed tracing or trace-context propagation. Realtime redaction is
restricted to `:fast` and the declarative `:entities` and `:max_depth` options.
Unknown options fail startup. Realtime parameter graphs retain the request
logger's structural limits and add a fixed 4 KiB ceiling across cumulative key
and scalar value text; payloads over that ceiling become `[FILTERED]` before
PII recognition. Structs and tuple-bearing terms, including keyword lists, fail
closed without protocol dispatch. Raw topics and event names are never logged:
only configured topic patterns and allow-listed event names are emitted.
Phoenix discard and keep filter configuration is limited to 256 nonempty
parameter names and 4 KiB of cumulative name text; keep names are compiled into
map lookups before realtime events are handled.
Configured labels containing control or directional formatting codepoints fail
startup, and emitted event labels come from owned startup configuration.
Oversized topics fail closed before content validation. Both handlers reject
startup while the corresponding Phoenix default logger handler remains
attached.

## Optional Dependencies And Assets

Obscura requires Elixir 1.18 or later and uses the built-in `JSON` module.
Telemetry is its only required external runtime dependency. Jason is used by
repository tooling and may also be pulled in by optional dependencies.
The `:fast` profile needs no model dependency or asset.
[HTTP request redaction and Phoenix request logging](logger-and-plug.md#plug-compatible-helper)
require the optional `plug` dependency.

- parser-backed phone validation uses optional `ex_phone_number`;
- broad NER uses optional Nx, Bumblebee, an explicit backend, tokenizers, and
  model assets;
- native Privacy Filter uses optional Nx, Safetensors, an explicit backend,
  and a local checkpoint;
- GLiNER/Ortex uses optional Ortex and Tokenizers and remains experimental;
- Emily and EXLA are development/runtime choices and are never selected as
  proof of GPU execution without backend metadata.

No model weights ship in the Hex package. Ordinary analysis and redaction never
download assets. Explicit profile preparation defaults to cache-only, online
preparation requires deployer authorization, and scheduled model CI uses
pre-provisioned caches.

## Versioning Policy Below 1.0

Before 1.0, each minor release starts a compatibility line. For example,
applications using `~> 0.4.0` can take patch updates within `0.4.x` and
review migration guidance before adopting `0.5.0`.

- Patch releases preserve stable contracts, including documented defaults
  and accepted options.
- Minor releases may intentionally change stable contracts when the
  [migration requirements](#deprecation-and-migration) are met.
- Experimental and internal APIs may change in any release.

A breaking change includes removing or renaming a stable function, changing an
arity, narrowing accepted documented inputs, changing outer return tuples,
removing/renaming stable struct fields, removing/repurposing stable codes,
changing operator defaults or schemas, changing stable profile identity, or
adding a required behaviour callback.

## Deprecation And Migration

Before 1.0, an intentional breaking change in a minor release requires
the following evidence. There is no mandatory waiting period.

1. Identify the change in the changelog and explain which callers it affects.
2. Show how to migrate in the release notes, including the replacement for
   removed options and the effects of changed defaults.
3. Test the replacement contract and review regressions against the previous
   release. Update the machine-readable baseline when its contents change.

For example, the [0.5.0 migration guide](../RELEASE_NOTES.md#upgrade-checklist)
covers option validation and the move to repository-only tooling.

Starting with 1.0, stable breaking changes require a major release. Announce
deprecations at least one minor release and 90 days before removal. Provide
a warning where practical, keep tests for both contracts during the transition,
and publish migration instructions.

An urgent security or data-corruption fix may remove unsafe behavior
immediately. Document the risk and migration steps in a security notice.
All release checks still apply.

## Contract Evidence

`test/obscura/public_api_contract_test.exs` verifies the machine-readable API
baseline. `test/obscura/documented_examples_test.exs` exercises the
dependency-light examples and verifies the documented-example evidence
registry. Optional model examples point to tagged integration tests and never
download assets during the base suite.
