# Operator privacy benchmark

[Redaction coverage](../redaction_coverage/README.md) measures how much
annotated text gets replaced. A fully replaced identifier can still reach
the wrong callback or be recoverable with the wrong vault. This benchmark
checks those effects with synthetic values.

## Run

```sh
mix run eval/operator_privacy/run.exs --profile fast

MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise \
  mix run eval/operator_privacy/run.exs \
  --output eval/reports/hybrid-redaction/operator-privacy.json
```

Repeat `--profile` to select several profiles. Omitting it runs all four.
Profiles load offline and require their model assets to be cached locally.
The runner always checks supplied spans once. It writes JSON to
`eval/reports/operator-privacy.json` by default and exits unsuccessfully
if any case fails. The report records the Git HEAD, counts by operator,
and failing scenario identifiers and checks. It omits source values,
tokens, hashes and callback payloads. Git HEAD excludes local edits.

## What a pass means

Each profile runs 240 calls to `Obscura.redact/2`. Each input starts with
`Address: 123 Oak Street |` followed by a labeled identifier. The matrix
combines all of the following choices.

- Five identifiers include an SSN, phone number, credit card, email and location.
- The address uses a separate vault or a mask with `keep_last: 4`.
- The identifier uses replacement, deletion, a two-character suffix mask,
  hashing, a callback, its own vault, a vault inherited from the default
  operator, or the default placeholder.
- The policy is implicit, `:prefer_longer` or `:prefer_higher_confidence`.

Another 96 cases call `Obscura.anonymize/3` with known boundaries for a
contact name split across lines and a location in prose. This isolates
overlap handling from whether a profile detects those two examples.

Every case checks the replacements and final text, verifies any hash
against the original identifier, checks the exact callback invocations,
and inspects both vaults. Restoring with just one vault must recover only
the text assigned to it. A cut address mask must reveal no suffix.

## Comparison

The same benchmark ran against the code at `5d19cea` and the new resolver.

| Cases | `5d19cea` passed | New resolver passed |
| --- | ---: | ---: |
| Supplied spans | 81/96 | 96/96 |
| `:fast` | 240/240 | 240/240 |
| `:efficient` | 201/240 | 240/240 |
| `:balanced` | 240/240 | 240/240 |
| `:accurate` | 240/240 | 240/240 |

All 15 supplied-span failures involved the wrapped name. Three used a
mask and 12 used an explicit or inherited vault. All 39 profile failures
involved `:efficient` labeling an entire address line as a location.
Six of those cases failed the callback input check.

Multiple configurations exercise the same inputs.
These counts measure conformance on the matrix. They do not estimate a
production PII exposure rate.
