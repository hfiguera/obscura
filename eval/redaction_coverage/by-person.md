# Person and organization matches after “by”

Compared with `6be64ce`, each stable profile made 14 fewer incorrect person
predictions. All 14 overlapped company annotations in the Nemotron selection.
Each profile kept the same exact person matches and the same default
redaction ranges across the 37 documents that triggered the original rule.

## Results

The [frozen selections](README.md#method) contain 2,648 documents, 2,015
person annotations and 8,933 annotations overall. The first three counts
in each row were unchanged.

| Profile | Exact person matches (recall) | Person spans fully redacted | All spans fully redacted | Strict precision, eight entities |
| --- | ---: | ---: | ---: | ---: |
| `:fast` | 567 (28.14%) | 630 | 3,141 | 82.39% → 82.96% |
| `:efficient` | 1,232 (61.14%) | 1,828 | 4,998 | 64.32% → 64.53% |
| `:balanced` | 1,427 (70.82%) | 1,832 | 5,220 | 75.26% → 75.53% |
| `:accurate` | 1,427 (70.82%) | 1,832 | 5,239 | 75.10% → 75.36% |

## Method and limits

- For exact person recall, call `Obscura.analyze/2` with `entities: [:person]`
  on every document and compare both byte offsets with the person annotations.
  The baseline replay used the original `PersonName` module. Each profile
  matched exactly the same person annotations before and after the change.
- For coverage and precision, run the [coverage runner](run.exs) with
  `--with-precision`. The default redaction pass includes organizations in
  all four profiles after this change. The separate precision pass requests
  the same eight entities on both revisions and excludes organizations.
  Strict precision divides pooled exact matches by all predictions.
- In a separate check with 12 invented author names and 12 business or
  institution names after “by”, each profile retained all 12 authors.
  Company matches labeled as people fell from 12 to zero per profile.
  Default redaction masked all 24 names after the change.

These results address the [observed company matches](hybrid-comparison.md).
The suffix rule can still miss organizations without a recognized ending,
and a surname can coincide with a suffix. Model predictions are independent.

## Follow-up on byline boundaries

We compared the boundary fix with `cb469f1` (PR #40) on the same frozen
selections. All 14 organization matches and 25 person matches from the
original byline rule retained their labels and byte offsets. The updated
rule found two additional annotated people in Synth V2. Both surnames
began with a capital letter outside ASCII.

| Profile | Exact person matches / 2,015 | Strict precision, eight entities | Fully redacted spans / 8,933 |
| --- | ---: | ---: | ---: |
| `:fast` | 567 → 569 | 82.96% → 82.97% | 3,141 → 3,143 |
| `:efficient` | 1,232 → 1,232 | 64.53% → 64.53% | 4,998 → 4,998 |
| `:balanced` | 1,427 → 1,427 | 75.53% → 75.53% | 5,220 → 5,220 |
| `:accurate` | 1,427 → 1,427 | 75.36% → 75.36% | 5,239 → 5,239 |

Each profile retained every previously matched person span. We replayed
default redaction with both versions of the rule on the 39 documents
matched by either version. No previously redacted byte became visible.
`:fast` protected 27 additional bytes, all within the two person annotations.
The other three profiles already covered those names.

A separate check used 12 author examples and 12 organization examples per
profile. Person-only requests masked the intended name in all 12 author
examples and left all 12 organizations untouched. Default redaction masked
all 24 names. In “Signed by Jordan Bank, MD.”, the three model-backed
profiles independently labeled “MD” as a location and masked it on both
revisions. The byline rule itself stops at the comma.

## Multiline bylines and operator isolation

On the frozen selections, the 27 author matches and 14 organization matches
from `bf159d1` (PR #41) all stayed on one line. We therefore checked operator
inputs separately with synthetic multiline bylines and the four live stable
profiles.

Before the change, each profile included text from the next line in the
person-only callback on all 24 examples with a following field, email or
company. With default redaction an overlap with an email could also prevent
the author callback from running.

After the change each profile passed the following checks.

- 37 byline examples, including LF, indented CRLF, wrapped names, credentials,
  contact fields and company affiliations. We checked the exact callback
  inputs with default and person-only redaction. A second person detected
  in a labeled field could be handled separately.
- 28 email examples using 14 addresses and two line endings, also tested
  with both entity selections. No email content reached a person callback.
  This included an Efficient prediction that combined the author and an
  entire email in one person span.
- 12 vault configurations using two email addresses, two line endings and
  three conflict policies. Plain text and structured input produced the
  same tokens. Looking up each token in its assigned vault returned exactly
  the author or the email address.

The full 2,648-document comparison retained the PR #41 results for all four
profiles in the table above. All person-only predictions matched the
baseline byte for byte. These checks cover the tested layouts and validated
email syntax. They cannot establish the correct boundary for every unlabeled
line of free text.
