# Adversarial privacy holdout

The generator builds synthetic records and their expected byte ranges before
calling Obscura. It imports no recognizer rules, fixtures or model predictions.
The check runs independently of the [operator matrix](../operator_privacy/README.md).
Use different seeds for development and evaluation. Version 2 generates 352
records per seed. The first 192 retain the original IDs and combinations.

- Four languages use English, French, Spanish and Portuguese language options,
  local names, localities and field labels. The address anchors and street
  suffixes are English.
- Three layouts use an inline field, a wrapped field and a structured note
  with an indented CRLF and a Unicode prefix.
- Four independent fields contain a name, reference number, email or phone.
- Four address policies use default replacement, a four-character suffix
  mask, a callback or a reversible token.

The other 160 records combine five layouts with two variants, four
languages and four operators. These layouts move the line break after
the house number, put the unit after a semicolon in prose, use an
unfamiliar street suffix, place a full-width delimiter after a country
or insert a passport or name between a wrapped unit and the locality.
Street names include French forms. The address anchors remain English.

In the country layout the street uses explicit replacement. The location
operator must receive only the country. The remaining layouts exercise
the address operator. The expected locality is checked separately when
it follows an independent field.

The seed varies the street, unit, delimiters, punctuation, numbers and conflict
strategy. The oracle checks address coverage including formatting, complete
replacement of each independent value, reader boundaries, mask output,
callback arguments, actual vault entries, restored text and an unchanged
trailing control line. A reader may include a leading field label up to the
start of the independent value. Conservative replacement of a partial field
is allowed. The [operator matrix](../operator_privacy/README.md) separately
checks exact routing and token round trips for known boundaries.

## Reproduce

Run the same script against both revisions, with cached model assets and
dependencies available in each checkout. For example, from the candidate
checkout with a separate checkout of `9121378` in `../obscura-before` run

```sh
export MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
runner="$PWD/eval/privacy_holdout/run.exs"
reports="$PWD/eval/reports/hybrid-redaction"
(cd ../obscura-before && mix run "$runner" --seed 80391 --record \
  --output "$reports/holdout-v2-9121378.json")
mix run "$runner" --seed 80391 --baseline "$reports/holdout-v2-9121378.json" \
  --output "$reports/holdout-v2-boundary.json"
```

For a local development check run
`mix run eval/privacy_holdout/run.exs --seed 119 --profile fast`.
Repeat `--profile` to select several profiles. The runner writes counts,
case IDs, dimensions and failed check names. It omits values, hashes of
individual identifiers, tokens and callback inputs. The corpus fingerprint
covers all generated records. Comparisons reject different fingerprints
or protocols and list newly failing checks by case. Any failed case makes
the command exit unsuccessfully unless `--record` is set for a baseline.
The revision is Git HEAD, which excludes working edits. For archived
builds without Git metadata, set `OBSCURA_HOLDOUT_REVISION` to the archived SHA.

## Version 2 results

The expanded benchmark ran with seed 80391 on both revisions. The corpus
fingerprint was
`AA04AC8A7290BA9F7C59CF67BDB990E675FF166D210929799D7F60EC6FC40890`.

| Profile | Before at `9121378` | With boundary fixes |
| --- | ---: | ---: |
| `:fast` | 200/352 | 352/352 |
| `:efficient` | 222/352 | 352/352 |
| `:balanced` | 209/352 | 352/352 |
| `:accurate` | 209/352 | 352/352 |
| Total | 840/1,408 | 1,408/1,408 |

All 768 original checks passed on both builds. The additional 640 checks
exercise known classes of errors using generated variants. The benchmark
measures conformance on these layouts. It cannot estimate the frequency
of these errors in production.

## Version 1 results

The generator and seed 80391 were fixed before the parser change. The same
records ran on three builds with corpus fingerprint
`0E4D39AABDAAA70A688D0BE7D93D55C81E749E4E7E19CD1E98310AF696717D74`.

| Profile | main at `0d32408` | Before at `e842635` | With parser |
| --- | ---: | ---: | ---: |
| `:fast` | 14/192 | 166/192 | 192/192 |
| `:efficient` | 33/192 | 172/192 | 192/192 |
| `:balanced` | 0/192 | 165/192 | 192/192 |
| `:accurate` | 0/192 | 165/192 | 192/192 |
| Total | 47/768 | 668/768 | 768/768 |

On main both hybrid profiles missed at least one byte of the address in
every record. A failed record can also reflect a formatting gap or incorrect
operator routing. These totals measure conformance on this synthetic matrix.
They cannot estimate a production leak rate. Once cases have been inspected,
retain them for regression testing and choose a fresh seed for the next blind
run. A new seed samples the same family of formats.
