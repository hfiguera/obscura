# Unreleased

## Apple GPU migration

This breaking change affects applications and benchmark runners selecting
Emily. The core package still has no required ML dependency. Fast, Efficient,
EXLA and the Ortex CPU GLiNER profile keep their existing backends.

1. Replace `{:emily, "~> 1.4"}` with `{:emlx, "~> 0.6.0"}` in the host
   application, resolve dependencies and rebuild. The default Apple Silicon
   archive needs macOS 26.2+. The older-system compatibility build is untested.
2. Select `real_model_backend: :emlx` for Balanced and Accurate, or
   `backend: :emlx` for Privacy Filter.
   Replace `--backend emily` with `--backend emlx`. Set the corresponding
   `OBSCURA_REAL_MODEL_BACKEND` or `OBSCURA_PRIVACY_FILTER_BACKEND`
   to `emlx`. For repository tooling,
   replace `OBSCURA_MLX_MODEL=1` with `OBSCURA_EMLX_MODEL=1`.
3. Remove `emily_device`, `emily_fallback`, `OBSCURA_EMILY_DEVICE` and
   `OBSCURA_EMILY_FALLBACK`. Obscura's EMLX path requires a GPU and fails
   on setup errors. For CPU use, select an appropriate EXLA target or
   BinaryBackend for correctness checks. There is no implicit substitution.
4. Review thresholds and memory on representative inputs. Confidence scores
   can shift, and one OpenMed redaction changed in our sample. NER and
   Privacy Filter change global Nx defaults. Keep one backend per VM.
   See [EMLX setup and queue tuning](docs/optional-dependencies-and-assets.md#experimental-emlx-on-apple-silicon).
5. Operational reports use schema version 2 and identify Apple runs as `apple_emlx`, use
   `fallback_policy` and report `emlx_active` and `emlx_cache` allocator
   metrics. Keep historical reports under their original backend labels.

## GLiNER on Ortex

The experimental `Obscura.Recognizer.GLiNER.Native` adapter and
`:hybrid_gliner_urchade_native` evaluation profile have been removed.
The `:hybrid_gliner_urchade` profile still uses Ortex CPU with the same
ONNX assets and thresholds.

Both Ortex adapters now use an upstream Git revision that supports Nx 1.1.
Replace the local Ortex path dependency with the
[pinned Git dependency](docs/optional-dependencies-and-assets.md#urchade-gliner-multi-pii)
at revision `57039814`, keep Tokenizers and run `mix deps.get`.

Remove `:coreml` from execution providers and use `[:cpu]` for Urchade.
Remove `coreml_options`, `profile_prefix` and calls to `finish_profiling/1`.
The `gliner_coreml` test suite has been retired. Code that directly uses
`Ortex.Backend` should avoid partial tensor reads, explicit copies and
deallocation, and unsupported tensor types such as FP8.

If you used the native adapter, prepare the
[Urchade ONNX export](docs/optional-dependencies-and-assets.md#urchade-gliner-multi-pii)
and pass its directory to `Obscura.Profile.prepare(:hybrid_gliner_urchade, model_dir: dir)`.
The old Safetensors bundle is incompatible. For direct calls, use
`Obscura.Recognizer.GLiNER.Ortex.build/1` with `model: :urchade_gliner_multi_pii_v1`,
remove `adapter: :native` and drop the GPU options. In repository tooling,
replace `OBSCURA_GLINER_NATIVE*` settings with `OBSCURA_GLINER_ORTEX=1`.
Point `OBSCURA_GLINER_MODEL_DIR` at the ONNX export for evaluation and
`OBSCURA_GLINER_URCHADE_MODEL_DIR` at the same directory for the Urchade tests.

Drop `:class_token_index` and `:embed_ent_token` from GLiNER options. The
adapter now rejects both keys. Existing model configuration files can keep
these fields. For Knowledgator Base and Edge, select `:full`, `:quantized`
or `:fp16` with `:onnx_variant` when building the serving. An explicit ONNX
path takes precedence. Urchade and NVIDIA exports only support `:full`.

## Optional Plug dependency

Obscura now requires only Telemetry for its core API. Applications using
`Obscura.Phoenix.Plug` or `Obscura.Phoenix.Logger` need Plug at runtime.
If Phoenix or another dependency already supplies a compatible version,
the existing pipeline and supervision configuration continue to work.
If you relied on Obscura to install Plug, add `{:plug, "~> 1.16"}` to
`deps/0` in `mix.exs`, run `mix deps.get`, and rebuild your release.

Without Plug, [the HTTP integrations](docs/logger-and-plug.md#plug-compatible-helper)
reject initialization. Analysis, redaction, and `Obscura.Logger` work
without Plug.

## Location operators across profiles

A place name in another field can be a security answer. All four profiles
now check the address line before passing a built-in location match to an
operator. When the boundary is unclear, a callback may receive fewer
values and a vault may restore less text. Add a dedicated recognizer for
secrets that must be protected even when location detection misses them.

**Known limitation.** With [formatted or annotated labels](docs/known-limitations.md#formatted-field-labels),
a location callback or vault can still receive a neighboring secret.
Check callback inputs and restored values before upgrading. In some
formats, Efficient can now invoke a callback that 0.5.4 skipped.

## Efficient operator inputs

In 0.5.4 a location operator could receive the entire field in
`Address: Boston | PIN 81936`. A replacement could hide the PIN in the
output while still sending it to application code or reversible storage.
With the updated boundary policy, a prediction of `Boston` passes only
`Boston` to the operator. The PIN remains hidden.

Review callbacks that parse whole addresses, hashes computed from expanded
fields and any previously stored tokens. The change applies to new calls.
It cannot change data already stored by a callback or vault. Keep the
existing model installation and pass complete analyzer results to
[anonymization](docs/operators.md#what-an-operator-can-read).

# Obscura 0.5.4

A custom rule can now turn `Employee ID: 483921, order: 672184` into
`Employee ID: [REDACTED], order: 672184` in any stable profile.
[Require a label](docs/recognizers.md#requiring-a-label) to distinguish
similar values on the same line. [Select a capture group](docs/recognizers.md#selecting-a-capture-group)
by name or number to pass only the sensitive value to validators,
operators and reversible storage. Tiktoken also reuses loaded encodings
and reduces work during tokenization.

## Updating from 0.5.3

Run `mix deps.update obscura` if your constraint permits 0.5.4.
The default profile, model assets and minimum Elixir version are unchanged.
Without these options, patterns still select the full match and context
remains a hint. If you used `capture` for your own metadata in pattern
maps, rename that key before upgrading.

When combining both options, keep the label outside the regex. The label
must precede the full match. An empty or unmatched optional group produces
no finding, so make the selected group mandatory for required redactions.

# Obscura 0.5.3

Custom recognizers now run alongside the detectors in all four stable
profiles. For example, you can hide an internal account number and keep
Friday visible in one Efficient call. See the
[account example](docs/recognizers.md#custom-rules-with-stable-profiles).

## Updating from 0.5.2

Run `mix deps.update obscura` if your constraint permits 0.5.3.
The default profile, model assets and minimum Elixir version are unchanged.

- In 0.5.2, Efficient and prepared Balanced and Accurate runtimes could
  ignore a custom rule for an existing entity or reject a new entity.
  Check that your rules match the intended values and that each new type
  is in `:entities`. Invalid recognizers can now return an error.
- With explicit Balanced or Accurate servings, custom rules no longer
  displace model detectors. String profile names now require the same
  servings as their atom equivalents. Check for additional matches.
- If you set `built_ins: false`, automatic built-in rules now stay off
  consistently. Remove that option or explicitly include `:default` in
  `:recognizers` if you need them. Verify the final text and operator
  inputs before upgrading.

# Obscura 0.5.2

Fast and Efficient now recognize more postal layouts and explicit fields
such as city, destination and postcode. Efficient can also use an existing
location match to redact adjacent address fragments. This can protect more
of an address, but can also hide extra text or change the winning match
when entities overlap. Postal patterns do not verify deliverability.

## Updating from 0.5.1

Run `mix deps.update obscura` if your constraint permits 0.5.2. The default
remains Fast. The public API, minimum Elixir version and model assets are
unchanged. Check stored offsets, allow lists and custom operators against
representative addresses. Efficient keeps the original model span for
callbacks even when irreversible redaction covers additional bytes.

`Obscura.analyze_many/2` can copy slices of larger binaries before batch
processing. This can reduce garbage collection pressure when parsing large
payloads. Copies can temporarily increase memory usage while the original
payload remains live. Callers looping over `Obscura.redact/2` still control
the lifetime of their input buffers.

# Obscura 0.5.1

Fast and Efficient recognize more international email addresses, labeled
US Social Security numbers and international telephone formats. The default
profile remains `:fast` with deterministic phone recognition. The minimum
Elixir version, required dependencies and model assets are unchanged.

## Updating from 0.5.0

Run `mix deps.update obscura` if your version constraint already permits
0.5.1. Callers upgrading from 0.4.x should also follow the
[0.5.0 upgrade checklist](#upgrade-checklist).

Check custom operators, stored offsets and allow lists against representative
inputs. For example, an address with an internal apostrophe or a phone
number with an international prefix can now match in full. The operator
receives the entire matched value. Byte offsets still refer to the original
UTF-8 input.

## Optional hybrid phone detection

Applications using Fast or Efficient can add `{:ex_phone_number, "~> 0.4.12"}`
and pass `phone_parser: :hybrid` to validate additional candidates.
Set `phone_regions` for the national formats you expect. Deterministic
matches still apply, even outside those regions. Hybrid mode cannot be
combined with a custom `phone_validator`. See the
[phone recognition guide](https://github.com/hfiguera/obscura/blob/v0.5.1/docs/recognizers.md#hybrid-mode).

## Scanning improvements

Recognizers skip impossible IP and postal layouts, share phone scans,
reuse word offsets for names and parse inline addresses once when both
Address and Location are active. The shared records stay within a single
document. See the [release comparison](https://github.com/hfiguera/obscura/tree/v0.5.1/eval/release_governance).

---

# Obscura 0.5.0

Obscura now rejects misspelled and duplicate options before processing
input. This is a **breaking change** for callers that relied on ignored
keys or passed the same option more than once. The default profile remains
`:fast`. The Hex package contains the runtime and application commands.
Evaluation and benchmark commands run from a source checkout.

## Upgrade checklist

Use this checklist when upgrading from 0.4.0.

1. Set the dependency to `{:obscura, "~> 0.5.0"}` and run
   `mix deps.update obscura`. The minimum Elixir version remains 1.17.
   Keep the existing optional dependencies and verified model assets.
2. Audit option lists shared across operations and configurations built
   with `++`. Follow [strict option validation](#strict-option-validation)
   and test how your application handles a configuration error.
3. Move scripts that run the [repository commands](#repository-commands)
   to a matching source checkout. Application detection, redaction and
   profile setup commands remain available through Hex.
4. When comparing benchmark runs, keep using the same scoring definition.
   Existing `metrics.f1` values retain their compatibility meaning.

## Reading the new benchmark reports

Use `metrics.strict` for exact entity and byte-boundary matches. Use
`metrics.redaction_coverage` to check how much annotated text the default
replacements removed. This includes partial and exposed spans and the
share of replaced bytes outside annotations. Missing annotations can
inflate the over-redaction estimate. Prediction-only reports omit coverage.

See the [evaluation guide](https://github.com/hfiguera/obscura/blob/main/docs/evaluation-tooling.md)
and [release evidence](https://github.com/hfiguera/obscura/tree/main/eval/release_governance).

## Repository commands

The Hex package and production builds now omit evaluation, fixtures,
benchmarking and contributor tooling. All stable Mix commands remain
available. If you used any of the following experimental commands in an
application, run them from a matching Obscura source checkout instead.

- `obscura.ner.smoke`
- `obscura.operational.benchmark`, `obscura.operational.promote`
  and `obscura.operational.verify`
- `obscura.operational.soak`, `obscura.operational.soak.promote`
  and `obscura.operational.soak.verify`

Run `mix deps.get` in the checkout, then run `mix <task>` with the same
flags in `dev` or `test`. Existing model and asset requirements still apply. See
[repository commands](docs/cli.md#repository-commands) for examples.

## Strict option validation

Obscura 0.5.0 rejects unknown and duplicate option keys. Earlier releases
could silently ignore a typo such as `field_policy:` and leave the intended
field in the output. Correct it to `field_policies:`. A spelling suggestion
never changes the request.

1. Pass each function only the options it accepts. For a two-step workflow,
   separate detection options from replacement options.

   ```elixir
   text = "Send to jane@example.org"
   detection = [entities: [:email], include_text: false]
   replacement = [operators: %{email: %{type: :replace, value: "[PRIVATE]"}}]

   with {:ok, matches} <- Obscura.analyze(text, detection) do
     Obscura.anonymize(text, matches, replacement)
   end
   ```

2. Use `Keyword.merge(defaults, overrides)` for intentional overrides.
   Concatenating lists with `++` can produce duplicate keys. Keep field
   policies on structured calls and use `profile: runtime` for a prepared
   profile. Set `score_threshold` between 0 and 1 inclusive.
3. Handle `{:error, %Obscura.ConfigurationError{}}` alongside existing
   errors. Stop processing on failure and omit the original data from logs
   and outbound requests. Profile setup keeps its diagnostic contract.
   Validate Plug configuration at startup and remove repeated single-value
   flags from Mix commands.

See the [option reference](docs/public-api-stability.md#stable-option-schemas)
for scope and error details.

# Obscura 0.4.0

Obscura 0.4.0 changes the default detector and closes gaps in structured
redaction and logging. It also improves recognition of names, IBANs and
payment cards.

## Upgrading from 0.3.0

1. **Review the default profile.** The API and CLI now use `:fast`.
   Remove `profile: :regex_only` or select `profile: :fast`. Replace
   `--profile regex_only` with `--profile fast`. The old option is no
   longer accepted. Test callers that relied on omitted options too.
2. **Check callbacks and stored offsets.** Names, dates, addresses and local
   phone numbers can now trigger replacements without an explicit profile.
   To limit detection to the former identifier categories, pass
   `entities: [:email, :phone, :credit_card, :us_ssn, :iban, :ip_address, :url, :domain]`.
   Span boundaries can still change. See the [profile examples](docs/profiles.md#try-the-rules).
3. **Validate structured policies.** Remove duplicate or unknown rules.
   Use `:drop` or a fixed replacement for non-string fields. Check derived
   child policies and the shared depth limit. Context matching now uses
   the same options for text and structured values.
4. **Review identifier rules.** The IBAN recognizer checks national layouts
   against SWIFT registry release 103 as well as checksums. Selected
   12-digit cards now match. Check custom operators on adjacent numbers.
5. Keep the existing 0.3.0 optional dependency versions and verified
   Efficient assets. Elixir 1.17 remains the minimum.

## Logging security notice

Earlier helpers could expose sensitive keys, character lists, numbers,
opaque terms and credential fields. A dry run could supply unredacted
request parameters to the logger. Review affected log destinations and
previously retained data.

Logger and active Phoenix Plug modes reject dry runs. Use
`Obscura.Structured.analyze/2` for previews. Omit data on a Logger error.
Known credential fields are replaced in full by default. Include
`:req_headers` explicitly to protect request headers. Review any `:keep`
rules and configure application-specific secrets. See the
[logging guide](docs/logger-and-plug.md#credential-fields).

## Release verification

The [0.4.0 release review](https://github.com/hfiguera/obscura/tree/v0.4.0/eval/release_governance)
tracks comparisons with 0.3.0 and any outstanding release blockers.
See the [compatibility policy](docs/public-api-stability.md#deprecation-and-migration)
for the transition requirements.

# Obscura 0.3.0

Obscura 0.3.0 protects more of an address, phone number or URL while
keeping adjacent fields out of custom operators and reversible tokens.
It also fixes missed IPv4 addresses at the end of a sentence. For example,
`Host 192.0.2.1.` becomes `Host [IP_ADDRESS].` with the final period intact.

## Upgrading from 0.2.0

1. Set the Obscura requirement in `mix.exs` to `~> 0.3.0` and run
   `mix deps.update obscura` when the package is available. Elixir 1.17
   remains the minimum. The `:fast` profile works without model dependencies.
2. Review any explicit `entities:` lists and per-entity operators. A byline
   such as “by North Ridge Bank” now routes to `:organization`. An application
   that requests only `:person` can leave that organization visible.
3. Test representative inputs before deploying. Dates, street addresses,
   titles and names can have different boundaries. Balanced and Accurate
   now use more of the same rules as Fast. Check any stored offsets,
   replacement labels and assumptions about callback inputs.
4. When analyzing and anonymizing separately, keep the original string and
   pass the complete detection results to `Obscura.anonymize/3`. The new
   `coverage` field can protect additional bytes. Rebuilding spans from
   offsets can discard that protection. Handle
   `:overlapping_spans` without forwarding the original input.
5. Check explicit context policies. Both text and structured redaction now
   honor them. A policy that suppresses a match during analysis can also
   suppress it during redaction.

## Optional models

- **Efficient** can reuse the verified `efficient-v1` CPU assets. The
  installer still uses the binaries attached to v0.2.0.
- **Balanced and Accurate** require a coordinated upgrade to Nx 1.1 and
  Bumblebee 0.8. Remove overrides that pin Nx 0.x. Update your backend
  to Emily 1.4 or EXLA 1.1 as applicable, then rebuild and prepare the
  runtime. Review the model terms before deployment. Commercial use of
  the primary TNER model requires LDC for-profit membership.
- **Experimental integrations** using the native Privacy Filter need
  Safetensors 0.2. For GLiNER on Nx 1.x, use the compatible Ortex fork
  in the matching source checkout. It is excluded from the Hex package.

## What the evidence covers

The four stable profiles recovered the sentence-final IPv4 examples.
Balanced and Accurate recovered all 89 previously lost annotated bytes
per profile across four known cases, including the 28-byte provider name.
The replay checks these specific fixes. It does not estimate performance
on unseen inputs.

Some postal addresses remain only partially protected. Broader matching
can remove useful text. Fast and Efficient can still miss a care provider
in prose. Balanced tail latency varied across processes, so measure p95
on your own hardware before setting a latency budget.

See the [changelog](https://github.com/hfiguera/obscura/blob/main/CHANGELOG.md) for the detailed changes and
[release review](https://github.com/hfiguera/obscura/tree/main/eval/release_governance)
for the test results and release advisories.
