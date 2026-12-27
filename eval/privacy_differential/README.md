# Differential redaction release check

Run `mix run eval/privacy_differential/run.exs` locally. The same command runs
in `mix ci.base` with the offline fast profile and seed 17039. Version 2
runs **6,144 cases**. The first 2,048 keep the original IDs and synthetic
records. Another 1,024 records each run with four entity selections.

| New family | Example | Entity selections |
| --- | --- | --- |
| Compact units | `AptB` followed by a locality | Default, street address, street address plus location, email |
| CR-only records | Passport and postal lines after a street | Default, street address, street address plus location, email |
| Credentials after a place | `Canada PIN 81924` | Default, location, location plus email, email |
| International postal codes | `London SW1A 1AA` | Default, location, location plus email, email |

The three positive selections must cover every annotated byte of each
new record, even where main missed it. The email-only controls contain
no email and must return the original text unchanged. The corpus digest
includes the entity selections. `--count` sets the original sample count.
Every eight original rows add sixteen cases to the comparison.

The generator marks sensitive bytes as it builds each record. The check
compares final source ranges from direct redaction, analysis followed by
anonymization and batch analysis followed by anonymization. Each workflow
must retain every previously protected annotated byte, including bytes of
partially covered fields. Spaces, tabs, CR and LF are ignored. Gains on
another field or workflow cannot cancel a loss.

A separate check requires exactly one location callback with the expected
place name in each of the three workflows. It covers the original 256
mixed records and 1,024 explicit location selections across the two new
location families. This check also catches leaks that leave the output fully
covered. The [operator benchmark](../operator_privacy/README.md) covers
vaults, masks, hashes and supplied spans.

The checked-in reference comes from main at `0d32408`. Its JSON groups row
IDs by hexadecimal coverage mask, one bit per annotated byte per workflow,
in the order above. The runner checks the profile, protocol, seed, size,
corpus digest and row IDs before comparing masks. A mismatch, API error,
lost byte or incorrect callback fails the command. Failure reports use
row IDs and family names.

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
