# Differential redaction release check

Run `mix run eval/privacy_differential/run.exs` locally. The same command runs
in `mix ci.base` with the offline fast profile. It generates 2,048 synthetic
records using seed 17039. Eight families vary street suffixes, unit labels,
line breaks, country fields, identifier labels, separators, contact cards
and combinations of structured identifiers.

The generator marks sensitive bytes as it builds each record. The check
compares final source ranges from direct redaction, analysis followed by
anonymization and batch analysis followed by anonymization. Each workflow
must retain every previously protected annotated byte, including bytes of
partially covered fields. Spaces, tabs, CR and LF are ignored. Gains on
another field or workflow cannot cancel a loss.

For each of the 256 mixed records a separate check requires exactly one
location callback with the expected city in both direct and two-stage
redaction. This check also catches leaks that leave the output fully
covered. The [operator benchmark](../operator_privacy/README.md) covers
vaults, masks, hashes and supplied spans.

The checked-in reference comes from main at `0d32408`. Its JSON groups row
IDs by hexadecimal coverage mask, one bit per annotated byte per workflow,
in the order above. The runner checks the profile, protocol, seed, size,
corpus digest and row IDs before comparing masks. A mismatch, API error,
lost byte or incorrect callback fails the command. Failure reports use
row IDs and family names.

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
writes only the reference masks and provenance. It skips the absolute
callback assertion so older releases can be measured. Review changes
against the pinned reference before replacing `main.json`.
