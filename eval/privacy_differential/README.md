# Differential redaction release check

Run `mix run eval/privacy_differential/run.exs` locally. The same command runs
in `mix ci.base` with the offline fast profile and seed 17039. Version 5
runs **24,576 cases**. The first 18,432 retain their version 4 text,
IDs and filters. Another 1,536 records each run with four entity selections.

| Generated family | Example | Entity selections |
| --- | --- | --- |
| Compact units | `AptB` followed by a locality | Default, street address, street address plus location, email |
| CR-only records | Passport and postal lines after a street | Default, street address, street address plus location, email |
| Credentials after a place | `Canada PIN 81924` | Default, location, location plus email, email |
| International postal codes | `London SW1A 1AA` | Default, location, location plus email, email |
| Split and compact units | A unit label and value on separate lines, or `SuitePH1` | Default, street address, street address plus email, email |
| CR-only continuations | An unpunctuated PIN or an international locality | Default, street address, street address plus email, email |
| Locality formats | `10115 Berlin`, `Paris (France)`, `London, SW1A 1AA` | Default, location, location plus email, email |
| Personal fields | A name or secret phrase following a country | Default, location, location plus email, email |
| Legacy city templates | A passport after the city in a residence statement | Default, location, location plus email, email |
| Legacy street templates | A passport in an address answer or contact block | Default, street address, street address plus email, email |
| Trailing whitespace | An international address followed by blank lines | Default, location, location plus email, email |
| Intermediate lines | A building or wing before a unit and postcode | Default, street address, street address plus email, email |
| Separate city cells | A unit separator or explicit location label | Default, location, location plus email, email |
| Split street columns | A house number and street separated by a vertical bar | Default, street address, street address plus email, email |
| Postal name lines | A name followed by a passport number | Default, person, person plus email, email |
| Street instructions | A door or lockbox code after a street | Default, street address, street address plus email, email |
| Comma-separated access instructions | A lockbox or door code resembling a postcode | Default, street address, street address plus email, email |
| Intervening address cells | A recipient or unit before a city, optional state and standalone postcode | Default, location, location plus email, email |
| Wrapped credentials | A password, passcode or username on the line after a titled or billing name | Default, person, person plus email, email |
| Ambiguous localities | Idaho and ZIP, or a labeled town | Default, location, location plus email, email |
| Inline CR records | An international street and city followed by a country | Default, location, location plus email, email |
| Multi-line CR records | A building with a comma or several lines before the locality | Default, street address, street address plus email, email |

The three positive selections must cover every annotated byte of each
new record, even where main missed it. The email-only controls contain
no email and must return the original text unchanged. The corpus digest
includes the entity selections. `--count` sets the original sample count.
Every eight original rows add 88 cases to the comparison.

The generator marks sensitive bytes as it builds each record. The check
compares final source ranges from direct redaction, analysis followed by
anonymization and batch analysis followed by anonymization. Each workflow
must retain every previously protected annotated byte, including bytes of
partially covered fields. Spaces, tabs, CR and LF are ignored. Gains on
another field or workflow cannot cancel a loss. Structured redaction of
the same value in a map must produce identical text to direct redaction.

A separate check compares the exact values received by street, location
and person callbacks in 11,008 cases across all four workflows. A building
number and street name may be returned separately. An ambiguous street
split across columns must produce zero reads. Extra reads and missing
reads both fail. The [operator benchmark](../operator_privacy/README.md) covers
vaults, masks, hashes and supplied spans.

The checked-in reference comes from main at `0d32408`. Its JSON groups row
IDs by hexadecimal coverage mask, one bit per annotated byte per workflow,
in the order above. The runner checks the profile, protocol, seed, size,
corpus digest and row IDs before comparing masks. A mismatch, API error,
lost byte or incorrect callback fails the command. Failure reports use
row IDs and family names.

## Version 5 comparison

With seed 17039, `5ae4c51` lost coverage relative to main in 2,048
cases. The updated build retained every previously protected byte and
passed the absolute checks on new cases.

| Family | Cases with lost coverage on `5ae4c51` | After the fix |
| --- | ---: | ---: |
| Ambiguous localities | 512 | 0 |
| Inline CR records | 768 | 0 |
| Multi-line CR records | 768 | 0 |

The six added families also check callbacks with the default entity
selection and both positive filters. On the previous build, the direct
location callback received a recipient or unit in 768 cases and the
person callback received an adjacent credential in 768 cases. The street
callback failed to return just the street in 768 cases, including both
missing callbacks and reads that crossed into the access instructions.
All 4,608 added callback checks passed across all four workflows after
the fix. Counts include repeated inputs with different filters.

## Version 4 comparison

With seed 17039, `6f39362` lost protection relative to main in 2,435
cases. The updated build retained every previously covered byte.

| Family | Cases with lost coverage on `6f39362` | After the fix |
| --- | ---: | ---: |
| Trailing whitespace | 768 | 0 |
| Intermediate lines | 768 | 0 |
| Separate city cells | 512 | 0 |
| Split street columns | 387 | 0 |

On the same inputs, the previous build passed a neighboring passport to
the person callback in 512 direct calls and an access code to the street
callback in 512 more. The updated callbacks received only the expected
name or street. Counts include different filters on the same text.

## Version 3 comparison

With seed 17039, the previous build at `6823c0e` lost protected bytes
relative to main in 2,048 cases. The updated build had zero losses.

| Family | Cases with lost coverage on `6823c0e` | After the fix |
| --- | ---: | ---: |
| Split and compact units | 768 | 0 |
| CR-only continuations | 768 | 0 |
| Locality formats | 512 | 0 |

In a separate direct callback comparison, the previous build disclosed
neighboring values in all 512 personal field cases and 1,024 legacy
template cases with an explicit reader. It missed the expected city in
all 512 locality format cases. The updated build returned the exact
expected values in all four groups. Counts include repeated inputs with
different filters.

## Version 2 comparison

On seed 17039, the pre-fix build `cc6b698` lost protected bytes relative
to main in 1,961 cases. The corrected build had zero losses.

| Record family | Cases with lost coverage on `cc6b698` | After the fix |
| --- | ---: | ---: |
| Compact units | 681 | 0 |
| CR-only records | 768 | 0 |
| International postal codes | 512 | 0 |

The separate callback check caught a disclosure invisible to those counts.
In all 512 credential cases with an explicit location selection, the
pre-fix location callback received the adjacent code during direct
redaction. The corrected callback received just the expected place name
in all 512 cases. Counts include repeated inputs with different filters.

## Reproduce or refresh a reference

Use the candidate's generator for both builds. In a clean checkout of the
reference revision with its dependencies installed, run the candidate
script by absolute path. Then compare from the candidate checkout.

```sh
# From the candidate checkout
runner="$PWD/eval/privacy_differential/run.exs"
baseline="$(mktemp)"
(cd /path/to/reference && MIX_ENV=test mix run "$runner" --record "$baseline")
MIX_ENV=test mix run "$runner" --baseline "$baseline"
```

Use the same `--seed`, `--count` and `--profile` on both commands for a
separate comparison. Other profiles need their offline assets. Recording
writes only the reference masks and provenance. It skips the positive
coverage and callback assertions so older releases can be measured. Review changes
against the pinned reference before replacing `main.json`.
