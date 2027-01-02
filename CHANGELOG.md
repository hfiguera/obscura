# Changelog

All notable changes to Obscura are documented in this file.

## Unreleased

- Remove the experimental native GLiNER adapter and its evaluation profile.
  [Migrate to Ortex](RELEASE_NOTES.md#gliner-on-ortex) using an ONNX export.
  The public `:hybrid_gliner_urchade` profile continues to use Ortex CPU.
- Preserve GLiNER Edge token-level inference when overriding thresholds and
  honor `:onnx_variant` when loading a model. Remove the native-only
  `:class_token_index` and `:embed_ent_token` options.
- Replace the local Ortex fork with upstream revision `57039814` for Nx 1.1.
  The experimental adapters no longer support CoreML or provider profiling.
  [Update the Ortex dependency](RELEASE_NOTES.md#gliner-on-ortex) in host applications.

- **Breaking** — [Replace Emily with optional EMLX](RELEASE_NOTES.md#apple-gpu-migration)
  for Apple Silicon inference. This affects explicit backend selections in
  Balanced, Accurate and Privacy Filter.
- Add shared GPU command queues for concurrent Balanced and Accurate callers
  with `emlx_queues: 2` and support the Python-original Privacy Filter layout
  in EMLX parity checks.

- Make Plug optional. Applications that relied on Obscura to install Plug
  for HTTP request redaction or Phoenix request logging should
  [declare it directly](RELEASE_NOTES.md#optional-plug-dependency).

- Require Elixir 1.18 or later. The library and packaged Mix tasks use the
  built-in `JSON` module. Add Jason explicitly if your application relied on
  Obscura to install it. CLI JSON and installation receipts now use compact
  formatting. JSON parsing errors use native reasons or `JSON.DecodeError`.

- Check built-in location matches against adjacent address fields in all
  four profiles. Withhold ambiguous matches from callbacks, masks,
  hashes and vaults when a boundary is recognized. See the
  [limitation for formatted labels](docs/known-limitations.md#formatted-field-labels).
- Limit the values Efficient passes to location and person operators when
  expanding a labeled address or a name with a title. A neighboring PIN
  can stay redacted without entering a city callback, hash, mask or vault.
  See [operator boundaries](docs/operators.md#what-an-operator-can-read).

## 0.5.4

- Custom patterns can [select one regex capture group](docs/recognizers.md#selecting-a-capture-group)
  by name or number. This keeps surrounding text visible and limits
  validation, replacement and reversible storage to the selected value.
- Custom patterns can [require a preceding label](docs/recognizers.md#requiring-a-label)
  on the same line. This lets an application hide a labeled employee ID
  while keeping an adjacent order number visible.
- Reduce repeated work when loading Tiktoken encodings and merging token
  pairs. The tokenizer still returns the same token IDs and byte offsets.

## 0.5.3

- Run [custom recognizers](docs/recognizers.md#custom-rules-with-stable-profiles)
  alongside Efficient, Balanced and Accurate detectors, as Fast already does.
  Previously a profile could ignore a custom rule or lose model detections.
  Review redaction output when upgrading, especially if you set
  `built_ins: false`, which now consistently disables automatic built-in rules.

## 0.5.2

- Recognize more labeled locations and postal address layouts in Fast and
  Efficient. Additional matches can also redact ordinary text.
- Reuse existing location matches in Efficient to protect adjacent address
  fragments without expanding the model span passed to custom operators.
- Skip unnecessary postal scans and detach borrowed input strings in
  batch analysis to reduce retention of large backing binaries.

## 0.5.1

- Reduce repeated scanning in phone, location, address and IP recognition.
  Reuse word offsets for person names and share inline postal records
  between Address and Location within each document.
- Add opt-in [hybrid phone detection](docs/recognizers.md#hybrid-mode)
  for Fast and Efficient. Set `phone_parser: :hybrid` to validate additional
  candidates with the optional `ex_phone_number` dependency. The default
  remains deterministic.
- Extend Fast and Efficient recognition of international email addresses,
  labeled US Social Security numbers and international phone formats.
  Operators can now receive the complete address or dialing prefix where
  earlier releases matched a fragment. Review [recognition rules](docs/recognizers.md)
  if your application stores offsets or uses custom replacements.

## 0.5.0

See the [upgrade checklist](RELEASE_NOTES.md#upgrade-checklist) for migration steps.

- Add strict exact-match precision, recall, F1 and F2 alongside existing
  compatibility scores. Report default replacement coverage and the share
  of replaced bytes outside annotations on measured runs.
- Separate runtime offsets, entity lists and CLI profile parsing from
  evaluation code. Split benchmark execution, scoring and report promotion
  into smaller modules.
- Move evaluation, fixture and benchmark tooling out of the Hex package
  and production builds. See [repository commands](RELEASE_NOTES.md#repository-commands)
  for the seven experimental Mix commands that now require a source checkout.
- **Breaking change.** Public APIs reject unknown and duplicate option keys
  by default. Check callers that share keyword lists across operations.
  See [strict option validation](RELEASE_NOTES.md#strict-option-validation)
  for migration examples and error handling.
- Correct the experimental Stanford deidentifier policy to put the string
  label `"ID"` in `:low_score_labels`. The entity option requires atoms.
  The existing ignore list still excludes this label.

## 0.4.0

See the [upgrade checklist](RELEASE_NOTES.md#upgrading-from-030) before upgrading.

- Redact [credential fields](docs/logger-and-plug.md#credential-fields) in
  Logger, Phoenix request parameters, selected headers and realtime logs.
  Recognize common aliases across case and separator variations, including
  `refreshToken`, `client_secret`, `cookie` and `x-api-key`.

- Protect [Logger output](docs/logger-and-plug.md#logger-helpers) from
  sensitive keys, character lists, atoms, numbers and opaque values.
  Logger helpers and active Phoenix Plug modes now reject dry runs.
  Use `Obscura.Structured.analyze/2` for previews.

- Recognize [12-digit payment cards](docs/recognizers.md#payment-card-numbers)
  with a matching prefix or card label in all four profiles. Handle
  nonbreaking spaces and nearby numeric fields, preserve trailing hyphens
  and share format and Luhn checks with structured model validation.

- Detect [IBANs](docs/recognizers.md#ibans) in prose across all 89 national
  formats in SWIFT registry release 103. All profiles check the country
  layout and checksum. Values with a valid checksum but an invalid national
  layout are now rejected.

- Speed up structured redaction and token restoration for wide lists,
  keyword lists and maps with many matches. Preserve item paths, duplicate
  keyword keys, token assignment order and first-error behavior.
- Fix nested structured redaction. Derived structs now honor child policies,
  preserve full item paths and share the traversal depth limit. Redaction
  rules still cover repeated keys. Derived `:keep` and `:traverse` policies
  apply only to the declaring struct's fields.
- Reject malformed or duplicate field policies and return an error for
  string-only policies on non-string values. Whole-field operators now
  receive vault and token options. Ordinary `:drop` values survive traversal.
  See [field policies](docs/structured-redaction.md#field-policies).
- **Breaking change** — The API and CLI now use `:fast` by default.
  The former identifier-only profile has been removed. Remove its name
  from configuration or select `:fast`. Review newly detected names,
  dates, addresses and local phone numbers. Use [entity filters](docs/profiles.md#supported-entities)
  to restrict which types can trigger replacements and callbacks.
- Prevent a rejected full phone number from matching again as a local
  suffix when a custom parser or validator is configured.
- Recognize names in prose with a shared token parser across the four
  stable profiles. Introductions, dialogue, family relationships and
  nearby verbs can identify names with initials, particles or wrapped
  surnames. Keep adjacent compound field labels out of person callbacks.
  Review person operators, stored offsets and pattern metadata when
  upgrading.
- Honor `:context_match`, `:context_suffix_count` and `:context_min_score`
  when analyzing or redacting strings in structured data. These options
  now affect matches and validation just as they do for standalone text.

## 0.3.0

See the [release notes](RELEASE_NOTES.md) for the upgrade checklist.
The four stable profiles keep their public names. Detection boundaries,
labels and redacted output can change.

### Detection

- Extend date, time, street address, title and contact rules to Balanced
  and Accurate. Recognize more numbered streets, units, postal boxes,
  international phones and extensions. Skip timestamps before phone
  validation.
- Validate calendar dates, recognize adjacent times and keep separate time
  ranges distinct. Preserve Markdown field labels in contact blocks.
- Include URL ports, paths, queries and fragments. Preserve surrounding
  punctuation, including periods after IPv4 addresses.
- Handle wrapped author names, company suffixes, affiliations and neighboring
  contact fields. A company byline can now use the organization operator
  instead of the person operator.
- Recover context-supported postal and transit locations in the hybrid
  profiles. Recognize named care providers after explicit admission phrases
  as organizations without granting location readers the provider name.

### Redaction and privacy

- Carry extra protected byte ranges through overlap resolution. Keep nested
  identifiers and adjacent fields out of unrelated masks, callbacks and
  vault tokens. Preserve complete email tokens and protect deleted content
  during restoration.
- Fix crashes on overlapping spans and whitespace merging. Incompatible
  operator assignments can return `:overlapping_spans` before a callback
  or vault write for the affected string.
- Match whole words within token limits and detect language per batch input.
  Forward explicit context policies during redaction and respect prefix
  limits in structured values.
- Honor `telemetry: false` through anonymization, including nested values
  and whole-field operators.

### Dependencies and documentation

- Upgrade the optional stack to Nx 1.1, Bumblebee 0.8 and Safetensors 0.2.
  Use Emily 1.4 or EXLA 1.1 where applicable. Compile fixed-shape Emily NER
  models once during preparation with the default compiler options.
- Update the phone parser to 0.4.12 and refresh Plug, Phoenix, Telemetry
  and related dependencies. Update the experimental Ortex integration for
  Nx 1.x, including bounded reads, copying and deallocation.
- Simplify the README and ExDoc navigation, separate experimental APIs
  and add executable onboarding examples.

## 0.2.0 - 2026-09-05

- Added the stable `:efficient` CPU profile with deterministic recognition and
  native spaCy person/location NER on Apple Silicon macOS and glibc Linux.
- Added versioned, verified installation, pinned native builds, and a dedicated
  export environment that does not require Presidio or its evaluator.
- Improved form/name/location boundaries using a separate development set;
  retained the original policy under the experimental `:spacy_cpu` alias.
- Added untouched application-like accuracy evaluation, sustained workload
  validation for 1–4 workers, and native release compatibility checks.
- Preserved worker capacity when a caller abandons an unused reservation.
- Updated Nx, Bumblebee, Phoenix, and supporting dependencies while preserving
  the Elixir 1.17 minimum and dependency-light core.

## 0.1.3 - 2026-07-31

- Added opt-in privacy-safe Phoenix request logging that consumes a dedicated
  redacted assign while leaving controller parameters unchanged.
- Added opt-in privacy-safe Phoenix socket and channel telemetry loggers with
  omission-first payload policies, configured topic patterns and event names,
  bounded `:fast` redaction, and raw-default-logger conflict detection.
- Lowered the minimum supported Elixir version from 1.20 to 1.17 and added
  per-minor Elixir and Erlang/OTP compatibility lanes.
- Bounded realtime parameter analysis, owned allowed event labels, rejected
  unsafe configured labels, and rejected correlation metadata keys containing
  high-confidence PII recognized by the `:fast` profile.
- Added a 4 KiB realtime parameter-text ceiling so dense socket and channel
  payloads fail closed before synchronous PII recognition.
- Hardened realtime identifier validation against prefixed structured PII and
  bounded Phoenix parameter-filter configuration before event handling.
- Made the privacy-safe HTTP logger reject startup while any corresponding
  Phoenix default logger is attached, and made the Plug validate and normalize
  its integration options during `init/1`.
- Added real Phoenix endpoint coverage and a sustained real socket/channel
  redaction regression test.
- Synchronized operational load-runner workers before starting measurement so
  scheduler contention cannot produce empty reports.

## 0.1.2 - 2026-07-24

- Improved `:fast` latency and throughput, with the largest gains on large
  inputs containing small matches.
- Prevented returned analyzer results and recursively transparent callback
  metadata from retaining large source-binary allocations.
- Deferred dependency-light NLP and context artifacts until recognizers
  actually require them.
- Hardened custom recognizer validation, metadata ownership, and sanitized
  callback failure handling while preserving the stable extension contract.
- Expanded semantic-equivalence, binary-retention, malformed-input, and
  sustained-load verification for the `:fast` profile.
- Updated real-model smoke tests to use the stable `:replace` operator option.

## 0.1.1 - 2026-07-22

- Documented LDC's confirmation that commercial use of
  `tner/roberta-large-ontonotes5` requires an LDC for-profit membership.
- Added machine-readable asset licensing metadata plus preflight and
  preparation notices for the affected `:balanced` and `:accurate` profiles.
- Preserved model-asset manifest schema version 1 while adding licensing fields
  compatibly.
- Kept `:fast` dependency-light and unaffected by the TNER requirement.

## 0.1.0 - 2026-07-21

Initial public release.

- Added stable `:fast`, `:balanced`, and `:accurate` detection profiles.
- Added validated anonymization operators, structured redaction, reversible
  vaults, rehydration, and LLM workflow helpers.
- Added optional local model preparation with reusable runtimes and structured
  diagnostics.
- Added authoritative accuracy and operational evidence, security hardening,
  public API contracts, and package documentation.
