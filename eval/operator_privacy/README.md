# Operator privacy benchmark

[Redaction coverage](../redaction_coverage/README.md) measures how much
annotated text gets replaced. A fully replaced identifier can still reach
the wrong callback or be recoverable with the wrong vault. This benchmark
checks those effects with synthetic values.

For a labeled address, the postal parser separates the address from
adjacent fields. A recognizer can request coverage of additional byte
ranges without giving its operator access to them. Independent detections
keep their own operators. Any gaps in the requested ranges receive a fixed
irreversible replacement. The public analysis results carry these ranges
through `Obscura.analyze/2` and `Obscura.analyze_many/2`. Pass the full
result structs to `Obscura.anonymize/3` with the original input. A plain
map describes only its explicit span. The
[differential release check](../privacy_differential/README.md) compares
these workflows and verifies location callback inputs.

The postal recognizers determine coverage separately from operator input.
An unparsed unit such as `AptB` can require replacement without extending
the street reader. With only `:location` selected, `London SW1A 1AA`
can give the reader `London` while the postal suffix receives irreversible
replacement. The same rule keeps a PIN out of a country callback.

The [privacy holdout](../privacy_holdout/README.md) checks a separate set
of generated records against the same privacy requirements.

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

Version 5 runs 779 calls to `Obscura.redact/2` per profile and 108 calls
to `Obscura.anonymize/3` with supplied spans. The JSON report includes
`per_suite` and `per_operator` counts. The full run covers 3,224 cases.

### Independent identifiers

The original 240 cases per profile start with
`Address: 123 Oak Street |` followed by a labeled identifier. The matrix
combines all of the following choices.

- Five identifiers include an SSN, phone number, credit card, email and location.
- The address uses a separate vault or a mask with `keep_last: 4`.
- The identifier uses replacement, deletion, a two-character suffix mask,
  hashing, a callback, its own vault, a vault inherited from the default
  operator, or the default placeholder.
- The policy is implicit, `:prefer_longer` or `:prefer_higher_confidence`.

The original 96 supplied cases use known boundaries for a
contact name split across lines and a location in prose. This isolates
overlap handling from whether a profile detects those two examples.

Every case checks the replacements and final text, verifies any hash
against the original identifier, checks the exact callback invocations,
and inspects both vaults. Restoring with just one vault must recover only
the text assigned to it. A cut address mask must reveal no suffix.

### Generated postal formats

The runner generates 72 complete addresses from four unit layouts
(no unit, apartment, suite and a suite on its own line), three separators
(inline, LF and indented CRLF) and six locality formats. These include
multiword cities, full state names, two ZIP codes for the same street and
city, and a state abbreviation without a preceding comma.

Each format runs under five configurations for 360 cases per profile.

- Default redaction must leave only placeholders and whitespace after the
  address label. Different profiles can assign different entity labels.
- An address mask keeping one character must produce exactly that suffix
  with either a four-character default mask or a default callback. The
  callback must receive no input.
- An address vault must store and restore the entire generated value with
  either a default placeholder or a separate default vault. The latter
  must stay empty.

The test suite also generates street names, Unicode cities, unit spellings,
ZIP+4 codes, conflict strategies and separately labeled locations. Run
`mix test test/obscura/operator/postal_privacy_test.exs` to exercise those
properties without model assets. They also check that unfamiliar unit
formats cannot give a fallback callback or vault access to a city.

### Postal boundaries and explicit conflict policies

The `punctuation` suite combines six unit spellings with a one-character
address mask and three fallbacks. A weaker mask, callback or vault must
never expose more of the address. The `wrapped` suite combines four line
break patterns with eight city, region and ZIP formats. Default redaction
must leave only placeholders and whitespace after the address label.

The `policy_cuts` suite supplies overlapping spans for a titled person,
the title, an organization and a location. Deleting the title shortens
the person span enough to change which detection wins. Each case checks
that the title was deleted, the originally selected source ranges stay
covered, and trailing punctuation remains. It exercises masking and
replacement, both input orders and three explicit policies.

| Version 3 additions | `fd6c221` passed | With fixes |
| --- | ---: | ---: |
| Unit punctuation across four profiles | 0/72 | 72/72 |
| Wrapped localities across four profiles | 12/128 | 128/128 |
| Changes in conflict winners | 0/12 | 12/12 |

The original 2,496 checks passed in both runs. Each row counts cases.
Several cases exercise the same input with different operators or models.

### Fields on a wrapped address line

Version 4 adds 88 cases per profile in the `continuations` suite. Four
line breaks combine with six formats containing postal codes, multiple
labels, a passport or a multiword location. Another four formats put a
labelled or unlabelled name after the city, sometimes followed by a phone
number. These run with default replacement, a four-character address
mask, an address callback and an address vault.

Every byte of each independent value must be replaced, including bytes
missed by a partial detection. The callback and vault must receive exactly
the street and city. The mask must keep the final four characters of that
same address. Restoring the address token must recover only that address.

| Profile | `51da173` passed | With fixes |
| --- | ---: | ---: |
| `:fast` | 12/88 | 88/88 |
| `:efficient` | 32/88 | 88/88 |
| `:balanced` | 36/88 | 88/88 |
| `:accurate` | 36/88 | 88/88 |

All 2,708 earlier checks passed on both revisions.

### Address layouts and location readers

Version 5 adds 41 cases per profile in the `layouts` suite. Eleven records
cover a wrapped house number, an inline unit before the city, an unfamiliar
street suffix and several compact or parenthesized units. Each runs with
default replacement, a full address mask and deletion. The check verifies
that the protected source bytes are covered and remain absent after
rehydration. A following locality is checked even when a passport field
interrupts the address.

Two more records put a full-width pipe or semicolon after a labeled
location. Replacement, a two-character suffix mask, a callback and a vault
must protect the adjacent passport or name. The location callback and
vault must receive exactly the location. A masked location must expose
only its own final two characters.

| Profile | Layouts on `9121378` | With boundary fixes |
| --- | ---: | ---: |
| `:fast` | 2/41 | 41/41 |
| `:efficient` | 14/41 | 41/41 |
| `:balanced` | 2/41 | 41/41 |
| `:accurate` | 2/41 | 41/41 |

The 3,060 earlier checks passed on both builds. The total increased from
3,080 to 3,224 passing cases. The baseline used the version 5 runner and
evaluation module with the production modules from `9121378`.

## Postal comparison

The same version 2 benchmark ran on the production code at `2d4aec3` and
with the postal fixes. All 960 original profile checks and 96 supplied
checks passed in both runs.

| Generated postal cases | `2d4aec3` passed | With postal fixes |
| --- | ---: | ---: |
| `:fast` | 139/360 | 360/360 |
| `:efficient` | 67/360 | 360/360 |
| `:balanced` | 61/360 | 360/360 |
| `:accurate` | 64/360 | 360/360 |

These cases include exact mask and round-trip requirements. A mismatched
token or an unnecessarily suppressed suffix also fails a case. The counts
measure conformance to the expected operator behavior.

## Original identifier comparison

The original matrix ran against `5d19cea` and the resolver at `2d4aec3`.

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
