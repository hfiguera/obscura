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

## Inline bylines and operator isolation

We replayed 75 synthetic examples per stable profile against PR #42
(`fc5ecda`) and the inline boundary fix. Each set used 25 examples with
a space, 25 with a tab and 25 with a newline. We checked the exact value
sent to the person operator for “Signed by Maya Patel” followed by an
email address, a labeled email or a labeled phone number.

| Profile | Incorrect person-only callbacks on PR #42 | After the fix |
| --- | ---: | ---: |
| Fast | 42 / 75 | 0 / 75 |
| Efficient | 43 / 75 | 0 / 75 |
| Balanced | 42 / 75 | 0 / 75 |
| Accurate | 42 / 75 | 0 / 75 |

On PR #42 all four profiles included part of an inline label in 42 cases
each. Efficient also passed the full address in “Signed by Maya Patel
Jane.Smith@example.com” to the person callback and stored it in the person
vault. With default redaction the overlapping predictions suppressed the
author callback. All 25 newline controls passed on every profile.

After the fix, all 300 person-only and 300 default checks passed. In each
case the author callback received only `Maya Patel`. We also compared plain
text and structured redaction across five separators or labels, two email
addresses, three conflict policies and both entity selections. All 240
pairs produced matching tokens. Person tokens restored only the author.
Default redaction stored the complete address in the email vault, and
person-only redaction left the address in the text.

On the 2,648 frozen documents, the byte offsets and labels of all 27
author and 14 organization matches were unchanged. Each profile kept
exactly the same person-only predictions as PR #42, including the two
Fast matches gained in PR #41. Strict precision and the counts of fully
redacted, partially redacted and exposed annotations also matched the
baseline. The callback and vault results above apply to the synthetic
layouts tested.

## Shared person boundaries

We compared the four stable profiles with PR #43 (`08e1be7`) using six
ways of introducing a name. Each synthetic case placed an email address
after “Maya Patel”. Four addresses varied the username, including dots,
hyphens and a plus tag. Each appeared after a space, tab, LF and CRLF.

Each case had to pass four checks. The person callback had to receive
exactly the name in both person-only and default redaction. A person-only
token had to restore just the name. With separate person and email vaults,
each token had to restore the exact value assigned to its vault.

| Context | Cases passing on PR #43 | Cases passing after the fix |
| --- | ---: | ---: |
| Follow up with | 0 / 64 | 64 / 64 |
| `assistant to` | 0 / 64 | 64 / 64 |
| `partner's name` | 0 / 64 | 64 / 64 |
| Signed by | 64 / 64 | 64 / 64 |
| Dr. | 48 / 64 | 64 / 64 |
| Billing address | 62 / 64 | 64 / 64 |
| **Total** | **174 / 384** | **384 / 384** |

On PR #43 the first three contexts could send an email username to a
person callback or vault. For “Follow up with”, pseudonymizing both fields
failed with overlapping spans in all 64 cases. Efficient also included a
title or leading space in some person values and combined a billing name
with an email. All 64 byline controls continued to pass.

We separately ran the 75 space, tab and newline examples from the inline
byline check in each of these six contexts. Each example used both
person-only and default redaction on all four profiles. All 3,600 callback
checks returned exactly `Maya Patel`. These synthetic cases measure
operator inputs for the tested layouts. They do not measure recall on
arbitrary prose.

On the 2,648 frozen documents, all 27 author and 14 organization matches
kept their labels and byte offsets. Every previously correct person span
remained correct. Fast, Balanced and Accurate produced identical person-only
predictions. Efficient changed one span by separating an honorific from a
name. Its exact person matches rose from 1,232 to 1,233 out of 2,015
(61.14% to 61.19%). We replayed default redaction on that document.
Only the unannotated space between the title and name became visible.

Efficient's strict precision across the eight common entities rose from
64.53% to 64.55% (2,811 to 2,812 correct predictions out of 4,356).
The other profiles retained their previous precision. Counts of fully
redacted, partially redacted and exposed spans were unchanged on all
four profiles across the 8,933 annotations.
