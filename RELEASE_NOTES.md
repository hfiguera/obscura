# Unreleased

The default for the API and CLI is now `:fast`. The former identifier-only
profile has been removed. Omit the profile option or select `:fast`.
Use [entity filters](docs/profiles.md#supported-entities) to limit detection.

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
