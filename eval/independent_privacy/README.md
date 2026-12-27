# Independent release check

Freeze these criteria before scoring. Compare the proposed change to
`c7061ec` and main at `0d32408` on all four stable profiles. This is a
regression gate for the library. It cannot certify text for publication.

* Require a passing standard test suite, differential check, operator
  matrix and privacy holdout. On the three development benchmarks require
  no loss of full coverage and no reduction in pooled strict exact-span
  precision on the fixed eight-label request for any profile compared with `c7061ec`.
* Require 512 unique documents, all calls successful and no previously
  protected annotated byte exposed in any document relative to either
  reference. Require the share of input bytes replaced outside annotations
  to grow by no more than one percentage point per profile vs `c7061ec`.
  Report all partial and exposed annotations even when both references miss them.
* Independently check 64 mixed records per profile. Require full protection
  of the adjacent identifier, no part of it in a person or street callback,
  retained mask suffix or reversible token. A blocked callback is allowed.
  A mismatch in corpus, missing result or failed check blocks release.

## Sampling plan

Use [Urchade's synthetic PII corpus](https://huggingface.co/datasets/urchade/synthetic-pii-ner-mistral-v1)
at revision `392d6853aaec28075253565350e0d17b9e0ffc0d`. This external
source was used to train a GLiNER model. The stable profiles evaluated
here do not use that model. Unseen means held apart from development
and benchmark selection on this branch. Pretraining overlap is unknown.

Join tokens with a single space and map inclusive token annotations to
half-open UTF-8 byte intervals. Use every label. Exclude duplicates and
development documents by normalized text. Order by SHA-256 of the joined
text, selecting 256 documents with an address and 256 without. Use the
first 64 distinct passport values in the same order for separate operator
probes. Keep the source, raw text and individual predictions local. Publish
aggregate metrics only. Do not tune on these rows. After scoring, a new
blind assessment requires a different sample.

## Results for the simplified overlap resolver

**Passed the independent regression criteria.** Each profile processed
512 documents with 4,619 annotated spans in 299,272 input bytes. Compared
with both references, zero previously protected annotated bytes became
visible. All 256 operator probes passed. The [aggregate report](results.json)
records the pinned inputs and results. No redaction rules were tuned on
this sample.

| Profile | Full on main | Full on `c7061ec` | Full now | Partial now | Exposed now | Bytes replaced outside labels |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `:fast` | 118 | 118 | 118 | 79 | 4,422 | 347 |
| `:efficient` | 1,136 | 1,139 | 1,139 | 737 | 2,743 | 32,319 |
| `:balanced` | 881 | 890 | 890 | 448 | 3,281 | 5,627 |
| `:accurate` | 881 | 890 | 890 | 448 | 3,281 | 5,627 |

The partial and exposed counts and bytes replaced outside labels also
matched `c7061ec`. The strongest full coverage was 24.66% for `:efficient`,
which removed 10.80% of all input bytes outside annotations. For
`:accurate` those figures were 19.27% and 1.88%. Missing annotations
can make legitimate replacements count as excess.

The sample includes 553 distinct label strings, including types outside
the supported scope. Joining tokens introduces spaces around punctuation.
For example, 148 of 151 email annotations contain spaces around the at
sign. These results show the limits of automatic detection on tokenized
input. They cannot estimate coverage on original production text.
The probes use synthetic surrounding fields and test isolation separately
from detection in the original documents.

## Reproduce

Use the [development inputs and cached models](../redaction_coverage/README.md#reproduce).
Run the [coverage and precision comparison](../redaction_coverage/hybrid-comparison.md),
[operator matrix](../operator_privacy/README.md), [generated holdout](../privacy_holdout/README.md)
and [differential check](../privacy_differential/README.md) separately.
The command below enforces the independent portion of the release criteria.
It needs two clean checkouts at the stated revisions with dependencies and
model assets prepared. Keep the local reference files private. They contain
source coordinates for each document.

```sh
set -e
export MIX_ENV=test OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
runner="$PWD/eval/independent_privacy/run.exs"
dir=$(mktemp -d)
source_url=https://huggingface.co/datasets/urchade/synthetic-pii-ner-mistral-v1
curl -fsSL "$source_url/resolve/392d6853aaec28075253565350e0d17b9e0ffc0d/data.json" -o "$dir/data.json"
mix run "$runner" prepare "$dir/data.json" "$dir/selection.json"
(cd ../obscura-main && mix run "$runner" record "$dir/selection.json" "$dir/main.json")
(cd ../obscura-c7061ec && mix run "$runner" record "$dir/selection.json" "$dir/prior.json")
mix run "$runner" check "$dir/selection.json" "$dir/main.json" "$dir/prior.json" "$dir/report.json"
```

The runner checks the source and selection SHA-256 digests, reference
commits and document counts. For each document and reference it intersects
the reference replacements with the union of annotated bytes, then counts
the bytes missing from the candidate replacements. Recovering bytes in a
different document cannot offset a loss. The operator probes alternate
between person and street templates, using three calls per record. Only
irreversible replacements count toward coverage of the inserted identifier.
The custom callback also checks that its input comes from the field prefix.
