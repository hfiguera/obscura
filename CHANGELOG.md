# Changelog

All notable changes to Obscura are documented in this file.

## Unreleased

- Keep recognized Markdown form labels visible when a numbered list
  triggers contact block redaction. Preserve protection for unknown keys
  and values across all four profiles.

- Keep full English weekdays and adjacent clock times with their dates
  in a single match and replacement. Preserve separate clock ranges and
  field boundaries.

- Restore context-dependent location matches in numbered postal addresses
  for Balanced and Accurate. Keep neighboring fields outside location
  operators and honor location allow lists when model text is hidden.

- Recognize local ISO timestamps, day-first dates with four-digit years,
  English month names and explicit clock times. Check calendar validity
  and require nearby context for compact dates and unmarked clocks.

- Redact complete HTTP, HTTPS and FTP URLs, including IP hosts, ports,
  paths, queries and fragments. Keep sentence punctuation and surrounding
  delimiters outside the URL span.

- Redact more international phone numbers, including dialing prefixes
  and extensions. Recognize additional local formats next to phone labels
  or call instructions in all four stable profiles.

- Recognize more numbered streets, units, ZIP codes and postal boxes in
  all four stable profiles. Keep new address components separate from
  neighboring fields and preserve existing callback and vault boundaries.

- Keep adjacent email addresses and field labels out of person callbacks
  and vaults across supported name contexts, including “Follow up with”.
  Separate verified titles from names before resolving model overlaps.

- Keep inline field labels and email addresses out of byline author
  callbacks and person vaults, including when a model predicts a longer
  name. Preserve the label and route detected emails to their own operator.

- Keep following email addresses, contact labels and company lines out
  of byline author spans and person operators. Preserve wrapped surnames
  and redact recognized affiliations with the organization operator.
- Keep names such as “Alex Bank Smith” and “Riley Bank Jr.” together in
  bylines. A title such as “Company Secretary” after a comma now stays
  outside the author's redaction.
- Classify names such as “North Ridge Bank” after “by” as `:organization`
  across the four stable profiles. Default redaction still masks them, now
  with the organization operator. Person-only requests no longer receive
  those matches from the `:by_person` rule.
- Compile fixed-shape NER models once during profile preparation with the
  default Emily compiler options. This avoids recompiling the model on
  each `:balanced` and `:accurate` request.
- Migrate the optional model stack to Nx 1.1, Bumblebee 0.8 and Safetensors
  0.2. Hosts using model profiles must update their Nx dependencies together.
  The tested accelerators are EXLA 1.1 and Emily 1.4. GLiNER users need the
  Nx 1.x compatible Ortex fork described in the
  [optional dependency guide](docs/optional-dependencies-and-assets.md).
- Honor element limits when reading Ortex tensors, support copying and
  deallocation, and reject unsupported element types before native conversion.
  Check the complete optional dependency graph against the lockfile in CI.
- Update the optional `ex_phone_number` parser to 0.4.12. Skip numeric
  timestamps before phone validation so a nearby phone label cannot turn
  a date and hour into a phone match.
- Update the locked Plug, Plug Crypto, Phoenix and Telemetry versions.
  Run `mix hex.audit` in pull request CI and remove the Rustler Precompiled
  override now that Makeup Syntect supports 0.10.
- Honor `telemetry: false` during anonymization in `Obscura.redact/2`, including
  nested strings and whole-field operators.
- Clarify that structured redaction leaves tuples opaque and show how to
  redact their contents in the README.
- Preserve the original conflict policy's coverage when a deletion or
  another privacy rule splits a winning span.
- Protect cities across blank lines, city labels and ZIP annotations.
  Unit punctuation no longer routes a city to a weaker fallback mask,
  a callback or another vault.
- Protect cities wrapped after an address comma. Keep apartment and suite
  numbers, cities, states and ZIP codes under the configured street address
  mask or vault when a location match uses the fallback operator.
- Resolve operator permissions using original span boundaries. Conflicting
  callback configurations now fail with `:overlapping_spans` before any
  callback or vault write for that string.
- Keep the location operator scoped to a separately detected field when
  a model labels the entire address line as a location.
- Enabled the extended deterministic date, street address, title, person,
  location and phone rules in `:balanced` and `:accurate`. Explicit entity
  lists still control the scope.
- Fixed partial exposure from overlapping detections. Redaction merges
  overlapping replacements and deletions even when other fields use masks.
- Restored detection of line-wrapped names after a title, including
  compound surnames and names before contact fields, appointment times
  or professional suffixes.
  Title and billing name rules stop before validated email addresses.
  A single billing name stays protected before a labeled contact field.
- Fixed nested deletions so an enclosing mask cannot expose deleted digits
  and restoring a vault token cannot recover deleted identifiers.
- Protected identifiers marked for hashing, replacement or masking from
  overlapping vault tokens, custom callbacks and less restrictive masks.
  The default replacement also protects an SSN inside a street address.
- Fixed email token collisions caused by masking or hashing a dotted
  username as a separate domain. Restoring the token recovers the full email.
- Routed nested identifiers to their assigned vaults, including the default
  vault. An enclosing partial mask can no longer expose a tokenized
  identifier's suffix.
- Preserved custom callbacks on separate identifiers after a street address
  when the address uses a vault or a partial mask.
- Kept wrapped contact names and locations in nearby sentences out of
  address tokens and visible mask suffixes.
- Preserved distinct address tokens when a default mask or hash also
  matches the city inside the address. Separately labeled locations such
  as a birthplace or destination keep their own operator.
- Fixed a crash when `merge_whitespace: true` joins the remaining pieces
  of two groups of overlapping detections.
- Fixed masking when a name overlaps an email or contains a domain.
  Anonymization keeps enclosing spans and protects any remaining bytes
  when crossing detections require separate operators.
- Fixed a crash when `:none`, `false` or `:presidio_like` leaves overlapping
  detections. Incompatible operators now return an `:overlapping_spans` error.

- Fixed whole-word context matching to exclude substring-only matches, respect
  token limits, and prevent phrases from crossing a detected span.
- Fixed batch language detection to detect each input's language and pass it
  to NLP engines and recognizers while preserving batching and result order.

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
