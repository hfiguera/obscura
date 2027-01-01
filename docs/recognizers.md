# Recognition rules and custom identifiers

For a list of entity names, see [supported entities](profiles.md#supported-entities).
To add a detector, choose the simplest option that fits your data.

- Match known values with a [deny list](#deny-lists).
- Exclude specific values with an [allow list](#allow-lists).
- Find identifiers with a predictable format using [inline patterns](#inline-patterns).
- Keep labels and suffixes visible by [selecting a capture group](#selecting-a-capture-group).
- Distinguish similar values by [requiring a label](#requiring-a-label).
- Use a [custom module](#custom-modules) for more complex logic.

## Built-In Recognizers

The default `:fast` profile detects identifiers like emails and phone
numbers. All four stable profiles use context rules for dates, times,
street addresses, names, places, titles, organizations and local phone
formats. The following sections describe where they apply.

## International email addresses

Fast and Efficient recognize Unicode letters and combining marks in email
addresses, internal apostrophes and domain names written in Unicode or
Punycode. For example, `jane.o'neil@example.org` and
`josé.garcía@bücher.de` each produce a single email match. Allow lists,
operators and vaults use the original spelling and UTF-8 byte offsets.

The rules check the shape of an address. They do not verify deliverability,
decode Punycode or support every quoted local part. Full-width separators
and invisible characters can still break a match.

## US Social Security numbers

The usual three-two-four format with hyphens requires no label. Fast and
Efficient also recognize nine digits written together, in three groups of
three separated by spaces, or in three-two-four groups separated by spaces
or periods. These variants need an immediate label such as `SSN:` or
`Social Security number` on the same line. The label stays outside the match.
The same area, group and serial checks apply to all forms.

An unlabeled order number stays outside this SSN rule. Structured redaction
already replaces the entire `:ssn` field by default. A key does not supply
context when scanning a string. Use a [field policy](structured-redaction.md#field-policies)
to drop or replace other known SSN fields regardless of formatting.

## Payment card numbers

All four profiles use `:credit_card` for credit and debit card numbers.
Obscura accepts 12 to 19 ASCII digits that pass the Luhn checksum.
A single space, nonbreaking space, narrow nonbreaking space or hyphen
can separate digits. The replacement covers the original separators
and ends at the last digit. If a separate space-delimited number makes
a candidate fail its checksum, Obscura can still recognize an intact
compact card number beside it.

[Mastercard’s rules for Maestro and Cirrus](https://www.mastercard.com/content/dam/public/mastercardcom/lac/cl/home/Reglas_y_Procedimientos_de_Seguridad.pdf#page=44)
allow 12-digit primary account numbers. These can resemble phone numbers
and business identifiers. For a 12-digit match, the deterministic scanner
requires either a [Maestro prefix listed by Visa](https://design.visa.com/patterns/card-input/)
(`50`, `56`–`58` or `6`) or an immediate card label such as `card number`,
`CC` or `PAN`. It excludes repeated digits, a leading plus sign, and
conflicting labels such as `phone`, `order` or `invoice`. With structured
model validation enabled, the model's card label supplies the context
and the same format and checksum checks apply.

Luhn alone cannot establish that a card was issued. Other identifiers
can pass the checksum. Mistyped numbers that fail Luhn and standalone
CVV or CVC codes fall outside this detector. Apply a
[structured field policy](structured-redaction.md#field-policies) to
sensitive payment fields that must always be removed.

## IBANs

All four profiles recognize `:iban` using the 89 national formats in
[SWIFT’s IBAN Registry, release 103 (September 2026)](https://www.swift.com/sites/default/files/files/iban-registry_4.pdf).
The format table is compiled into Obscura and works offline.

An IBAN starts with a two-letter country code and two check digits.
The country determines the exact length and which positions allow
letters, digits or both. Obscura verifies these rules and the international
MOD-97 checksum. For example, `from GB82 WEST 1234 5698 7654 32 today`
becomes `from [IBAN] today`. The original byte range includes the spaces.

Detection accepts compact or space-separated values in either case.
Ordinary spaces are allowed after the country code and between digits.
Print groups can also use nonbreaking spaces or narrow nonbreaking spaces.
Hyphens, line breaks and identifiers embedded in longer words are excluded.
The check cannot
establish whether an account exists or passes additional domestic bank
checks. SWIFT/BIC codes identify institutions and are outside `:iban`.

## Names in context

The four stable profiles use the same token parser for people in prose.
It looks at nearby words and punctuation on both sides of a candidate.
Evidence can come from an introduction, a full-name field, a family
relationship, a speech verb or a direct question. For example, it finds
`Lena` in `Lena, could I speak to your manager?` and both names in
`Nora Lee whispered to Jean-Luc.` The `:fast` profile replaces
`My name is Maya Chen and my email is maya@example.org.` with
`My name is [REDACTED] and my email is [EMAIL].`

The parser works on the original UTF-8 text. It accepts capitalized words,
initials, apostrophes, hyphens and particles such as `de la` and `van der`.
The cue determines whether a single name is enough. For example,
`My name is Ada` can match, while `Follow up with` needs at least two
parts. Each candidate can contain up to six tokens within 512 bytes.
Initials and particles need a following name. An explicit introduction
can disambiguate a surname. For example, `My name is Jordan Bank.`
matches `Jordan Bank`, while `Follow up with Jordan Bank.` needs more
evidence.

A single surname can wrap onto the next line. The original line break
stays in the span. After a complete name, two capitalized words followed
by a field delimiter can start a separate field. In
`My name is Maya Chen Next Appointment: Monday.`, the person operator
receives only `Maya Chen`. This heuristic can also split a long name
followed by a colon. Honorifics, bylines and postal contact blocks
retain separate layout rules.

These English cues have limits. A bare `Name:` label can refer to a product
or company, so it does not trigger this parser. Business suffixes and
placeholders can rule out a candidate, including some genuine surnames.
Lowercase names, scripts without letter case and long names can be missed
or only partly covered. Use field policies for known name fields.
Model-backed profiles can also find names outside these contexts.

## Bylines

The byline rules choose one label per match. For example, “by North Ridge
Bank” uses the `:organization` operator and “by Jordan Banks” uses the
`:person` operator. An exact suffix can also be a surname. A following
surname, generational suffix or credential helps identify the person in
“by Alex Bank Smith”, “by Riley Bank Jr.” and “by Jordan Bank PhD”.
In “by Maya Patel, Company Secretary”, the comma separates the job title
from the name. A credential after a comma also stays outside the person
span. Model predictions are independent of these rules.

An author's name can wrap across lines. In the following example, the
person operator receives only the first and last name, including the line
break between them.

```text
Written by Maya
Patel
North Ridge Bank
Email: Alex@example.com
```

The stable profiles treat a standalone organization with a recognized
suffix immediately after an author as a separate affiliation. The default
operators mask the author, organization and email separately. With
`entities: [:person]`, a validated email on the next line stays outside
the author span even when a model combines the two.

## Dates and times

All four stable profiles support `:date_time`. The recognizer checks
calendar validity, including leap years. Slash and dash dates with a
four-digit year can be month-first or day-first. The recognizer redacts
the matched text without interpreting an ambiguous date for the caller.
It also handles English month names such as `29 February 2024` and
`Feb 29, 2024`. An ISO timestamp such as `2024-02-29T09:15:03.125` stays
in one span, including a trailing `Z` or numeric offset when present.

An English weekday followed by a comma stays with a month-first date, as in
`Thursday, February 29, 2024`. For day-first dates only abbreviated weekdays
join the date, as in `Thu, 29 Feb 2024`. The recognizer checks the calendar date
without checking whether the weekday agrees. For named dates and slash
dates ending in a four-digit year, a single space can join the date to
a clock with seconds or an AM/PM marker. A callback receives
`29 Feb 2024 15:30:00` or `02/29/2024 3:30 PM` as one value. A tab,
line break or second space keeps the fields separate.

Compact dates need a cue such as `DOB: 20240229`. A single unmarked
clock needs a nearby word such as `time`, `at` or `until` on the same line.
Explicit markers and ranges such as `9:15 AM`, `14:00 UTC` and
`09:00–17:00` work without a label. The cue stays outside the replacement
and outside any callback or vault value.

Bare years, unlabeled eight-digit numbers and isolated `HH:MM` values
do not trigger this rule. The recognizer skips standard HTTP cookie
expiry attributes. Use a separate policy to protect cookie values.

## Person and contact boundaries

A space or tab can also separate an author and the next field. In
`Signed by Maya Patel E-mail: Jane.Smith@example.com`, the person
operator receives `Maya Patel` and the email operator receives
`Jane.Smith@example.com`. The label and its punctuation stay in the text.
A label requires a delimiter such as `:` or `=`, so a surname like
`City` can still be part of a name. A validated email can follow the
author directly after whitespace without a label.

The person recognizer also checks these boundaries for other supported
phrases, including `Follow up with`, `assistant to`, `partner's name`,
honorifics and billing names. For example, given
`Follow up with Maya Patel Jane.Smith@example.com`, a person-only operator
receives `Maya Patel` and leaves the address in the text. With both
operators configured, the person token restores `Maya Patel` and the
email token restores `Jane.Smith@example.com`.

A model may include a verified honorific, the next label or part of the
email in its person prediction. Obscura uses the recognized name boundaries
before applying score thresholds and resolving conflicts. When a prediction
extends into unverified text beyond these fields, Obscura keeps that text
masked without giving the combined value to a callback or a vault. Free-form
postal blocks retain their separate coverage checks.

These rules depend on a recognized name and evidence for the adjacent
field. An `@` alone can introduce a time, as in `Dr. Smith@10:30`.

## Street address components

All four stable profiles recognize a numbered street with a capitalized
name or ordinal and a common street suffix at the beginning of a line or
after a cue such as “at”, “ship to” or “street address”. In
`Ship to 77 Elm St., Suite 201, Boston, MA 02108`, the new rule returns
`77 Elm St`, `Suite 201` and `02108` as separate `:street_address` spans.
The location recognizer can independently identify the city.

A multiline block can also establish a street without a standard suffix
when a unit and locality with a ZIP follow it. Quoted replies can use
`>` at the start of each line. ZIP code labels, P.O. boxes and military
mailing addresses provide their own context. A bare five-digit number
or a unit number alone is insufficient.

These additional matches fill gaps in existing address rules. A field
already protected by a broader address match keeps its operator policy,
including any bytes that must be replaced without passing them to a
callback or reversible vault. These rules target common US postal formats
and do not validate deliverability.

## URLs

The `:url` recognizer matches HTTP, HTTPS and FTP links with a domain,
IPv4 address or bracketed IPv6 address. An explicit port must be in
`1..65535`. For example, in `See (https://[2001:db8::1]:8443/a(b)?id=7#top).`
the URL ends at `#top`. The surrounding parentheses and period remain in
the text. Invalid hosts and ports do not produce a shorter URL match.
An independently requested domain or IP address can still match.

The recognizer treats trailing sentence punctuation as prose and keeps
balanced parentheses and square brackets in paths and queries. Use percent
encoding when literal trailing punctuation is part of a sensitive value.
Whitespace, double quotes, vertical bars and angle brackets delimit links.
A comma or semicolon followed by a field label and colon can start a new
field. URLs containing user information before the host are outside this
rule. URL recognition alone does not guarantee credential removal.

The `:deterministic_plus` implementation suppresses duplicate URL/domain
matches for root links in generated "posted photo" text when both entities
are requested. A longer path or query keeps its URL match.

These additions are intentionally narrow. They improve supported Presidio-Research compatibility without making broad arbitrary name, organization, location, or free-form address regexes the default strategy.

## Phone numbers

The four stable profiles recognize international formats such as
`+44 (0)20 7123 4567` and `001-415-555-0132`. A recognized dialing prefix
and an extension such as `ext. 42` belong to the same phone span. A mask
that keeps the last digits therefore keeps digits from the extension.

Fast and Efficient also recognize formats such as `+49 30 901820`,
`+61 2 9374 4000`, `+44 7911 123456` and `+55 11 91234-5678`. Additional
national formats such as `02 9374 4000` require a nearby phone cue such
as `Mobile:`. These rules run without a parser. Supplying a parser module
or a validator function selects a separate validation path.

Short local numbers need stronger evidence. For example, `Call me on
555-0132` and a contact line reading `555-0132 office` qualify, while
`Order 555-0132` and a bare `555-0132` do not. The new formats match
groups on one line. A field label may appear on the preceding line.
Labels, separators between fields and adjacent credentials stay outside
the phone operator's input.

These are format checks. They do not verify that a phone number is
assigned or dialable. A caller-supplied validator can reject a candidate.

## Optional Phone Parser

### Hybrid mode

Fast and Efficient can use the optional `ex_phone_number` dependency to
find additional numbers while preserving deterministic matches.

```elixir
Obscura.analyze("Reach me on 02079460958",
  profile: :fast,
  entities: [:phone],
  phone_parser: :hybrid,
  phone_regions: ["GB"]
)
```

The fallback checks single-line candidates with a dialing cue such as
`+` or a parenthesized area code, or a nearby contact label. It skips
common date, ID and payment card shapes. A validated number can extend
one existing hit to cover a dialing prefix or extension. This changes
the offsets and the value passed to a redaction operator or allow list.
Hybrid results omit the normalized `:phone_e164` value.

With `ex_phone_number` 0.4.12, the first regional validation in a VM
compiles the installed numbering rules. Later requests reuse those rules
to skip impossible regions. The cache holds only dependency metadata.
Other versions use the parser's regular validation path.

`:phone_regions` controls national parsing in the fallback only. Numbers
beginning with `+` carry their own country code. Deterministic hits bypass
validation, so a region list cannot restrict all matches to those countries.
Choose regions for your traffic and measure the extra latency and false
positives. See [parser setup](optional-dependencies-and-assets.md#parser-backed-phone-validation).

Combining `:hybrid` with `:phone_validator` returns `:invalid_phone_validator`.
Other public profiles return `:invalid_phone_parser`. Without the optional
dependency, hybrid mode returns `{:error, {:missing_optional_dependency, :ex_phone_number}}`.

### Parser adapter

To run the parser on candidates including the standard formats, pass a module.

```elixir
Obscura.analyze(text,
  entities: [:phone],
  phone_parser: Obscura.Recognizer.Phone.ExPhoneNumberValidator
)
```

The dependency is optional:

```elixir
{:ex_phone_number, "~> 0.4.12", optional: true}
```

The parser scan skips numeric timestamps such as `2026-06-07 14:35:00`
before calling the validator. Phone-only redaction preserves the timestamp
and still processes a phone number immediately after it. Request `:date_time`
with `:fast` to detect the timestamp separately.

The parser can find more international numbers and increase false positives.
Check both on your data before enabling it. See the [parser setup](optional-dependencies-and-assets.md#parser-backed-phone-validation).

Optional parser settings:

- `:phone_regions`: region list for national numbers, defaulting to `US`, `GB`, `DE`, `FR`, `IL`, `IN`, `CA`, `BR`, `JP`, and `CN`.
- Plus-prefixed numbers are parsed without a default region.
- Parser candidates are post-filtered with Presidio-like evidence rules: plus-prefixed numbers, extension-bearing numbers, or national numbers with phone context are accepted; date-like, repeated digit, sequential digit, too-short, and junk candidates are rejected.
- Parser metadata records `:validation`, `:phone_region`, `:phone_e164`, and
  `:phone_number_type`. `:phone_e164` is normalized PII and remains available
  when `include_text: false`; that option suppresses `Result.text`, not
  documented recognizer metadata.

## NER Recognizer

`Obscura.Recognizer.NER` supports open-class entities with caller-provided serving:

```elixir
serving =
  Obscura.Recognizer.NER.FakeServing.new(%{
    "Alice works at Acme." => [
      %{label: "PER", start: 0, end: 5, score: 0.94},
      %{label: "ORG", start: 15, end: 19, score: 0.91}
    ]
  })

Obscura.analyze("Alice works at Acme.",
  entities: [:person, :organization],
  recognizers: [{Obscura.Recognizer.NER, serving: serving}]
)
```

See [custom model integration](model-backed-recognition.md) for label mapping, fake serving, optional analyzer-level NLP engines, Bumblebee/Nx serving hooks, and batch analysis.

## Custom Modules

A custom recognizer implements `Obscura.Recognizer`. The analyzer passes NLP artifacts in `opts[:nlp_artifacts]`, so custom recognizers can use token offsets, normalized tokens, and optional engine-populated model outputs without rebuilding tokenization or invoking model serving independently:

```elixir
defmodule TicketRecognizer do
  @behaviour Obscura.Recognizer

  alias Obscura.Analyzer.Result

  def name, do: :ticket
  def supported_entities, do: [:ticket]

  def analyze(text, opts) do
    artifacts = Keyword.fetch!(opts, :nlp_artifacts)

    for [{start, length}] <- Regex.scan(~r/TKT-\d{4}/, text, return: :index) do
      value = binary_part(text, start, length)

      %Result{
        entity: :ticket,
        start: start,
        end: start + length,
        byte_start: start,
        byte_end: start + length,
        score: 0.8,
        text: value,
        source_entity: "TICKET",
        recognizer: :ticket,
        metadata: %{token_count: length(artifacts.tokens)}
      }
    end
  end
end
```

Use it with analyzer options:

```elixir
Obscura.analyze("Ticket TKT-1234",
  entities: [:ticket],
  recognizers: [TicketRecognizer]
)
```

Returned fields must satisfy `Obscura.Analyzer.Result.t()`. In particular,
`recognizer` must be an atom or `nil`, `source_entity` must be a binary or
`nil`, and `explanation` must be a valid
`Obscura.Analyzer.Explanation`. Metadata may contain recursively transparent
Elixir values and ownership-safe functions. A function whose captured
environment contains a borrowed binary is rejected because that environment
cannot be rewritten safely. Improper terms and excessive nesting are also
rejected with a sanitized `:invalid_callback_result` error. Accepted binary
metadata is detached when it would otherwise retain an unrelated larger source
binary.

Metadata keys consumed by analyzer context processing are also type-checked
before post-processing. `:context_words`, `:negative_context_words`, and
`:weak_context_words` must be proper lists of string-convertible scalar values;
context flags must be booleans; and `:context_min_score` must be a non-negative
number. Malformed reserved metadata returns the same sanitized callback error
instead of reaching context processing.

## Inline Patterns

Use `Obscura.Recognizer.PatternDefinition` for project-local regexes without creating a module:

```elixir
employee_id =
  Obscura.Recognizer.PatternDefinition.new!(
    name: :employee_id,
    entity: :employee_id,
    patterns: [%{name: :employee_id_v1, regex: ~r/EMP-\d{6}/, score: 0.65}],
    context: ["employee"]
  )

Obscura.analyze("employee EMP-123456",
  entities: [:employee_id],
  recognizers: [employee_id],
  context: ["employee"],
  explain: true
)
```

Pattern definitions must use compiled regexes and explicit atom entities. Do not create atoms from external user data.

## Selecting a capture group

When a regex needs surrounding text to identify a value, set `capture` on
the pattern to select just the sensitive part. Here the label distinguishes
an employee ID from a six-digit order number.

```elixir
employee =
  Obscura.Recognizer.PatternDefinition.new!(
    name: :staff,
    entity: :employee_id,
    patterns: [
      %{
        name: :badge,
        regex: ~r/\bEmployee ID[: ]+(?<value>[0-9]{6})\b/iu,
        capture: "value",
        score: 0.95
      }
    ]
  )

{:ok, result} =
  Obscura.redact("Employee ID: 483921, order: 672184",
    entities: [:employee_id],
    recognizers: [employee]
  )

"Employee ID: [REDACTED], order: 672184" = result.text
```

Use a unique group name as a string or a positive, one-based group number.
In this example `capture: 1` selects the same six digits. Omit `capture`
to keep the entire match. Each pattern selects at most one group per match.
Use separate patterns for different sensitive fields. Include other entity
types you need in `:entities`.

- All four stable profiles use the selected group's original UTF-8 byte
  range for single and batch analysis, conflict resolution and redaction.
  Validation hooks, allow lists, custom operators and reversible vaults
  work with that value. A separate recognizer may still detect text
  outside the group.
- `new!/1` rejects unknown names, duplicate names for the selected group and
  invalid indexes. An optional group that did not participate or matched
  an empty string produces no finding. Make the group mandatory if every
  match must be protected. A capture outside the full match (for example,
  inside a lookbehind) or one that splits a UTF-8 character returns a
  recognizer error before the value reaches validation.
- A [required label](#requiring-a-label) must precede the **full regex
  match**. For `Employee ID HR-483921`, a rule with `context: ["Employee ID"]`,
  `context_policy: [require_label: true]`, the regex `~r/HR-(?<id>[0-9]{6})\b/`
  and `capture: "id"` leaves `Employee ID HR-` visible. Keep the label out
  of the regex when using this policy.

## Requiring a label

A six-digit employee ID can look exactly like an order number. If your
application labels employee IDs in free text, require the label next to
the value. A nearby word can otherwise apply to both numbers.

```elixir
employee =
  Obscura.Recognizer.PatternDefinition.new!(
    name: :staff,
    entity: :employee_id,
    patterns: [%{name: :numeric, regex: ~r/\b[0-9]{6}\b/u, score: 0.85}],
    context: ["employee ID", "employee_id", "employee number", "staff ID"],
    context_policy: [require_label: true, max_gap: 16]
  )

{:ok, result} =
  Obscura.redact("Employee ID: 483921, order: 672184",
    recognizers: [employee],
    entities: [:employee_id],
    operators: %{employee_id: %{type: :replace, value: "[EMPLOYEE_ID]"}}
  )

"Employee ID: [EMPLOYEE_ID], order: 672184" = result.text
```

This example requests only employee IDs. Include other entities you want
to protect in the same call. The policy applies to every pattern in this
definition, across all four stable profiles.

- Each alias in `:context` is a literal, case-insensitive label. Include
  punctuation and spelling variants explicitly. A letter, digit, combining
  mark, underscore or hyphen immediately before the label blocks the match.
- The label must precede the value on the same line. Separate them with
  spaces or tabs, a single `:`, `=` or `#` with optional surrounding spaces
  or tabs, or the word `is` surrounded by spaces or tabs. The entire
  separator must fit in `:max_gap` bytes (a positive integer, default 16).
- Obscura starts the value regex at the end of the separator, even when
  the regex could also match part of the label. For example, an optional
  department prefix can match `HR 483921` in `Employee ID HR 483921`
  without consuming `ID` in `Employee ID 483921`. Regex anchors and
  lookbehind still refer to the original document.
- Obscura tries the complete separator first. In `Employee ID is HR 483921`,
  the value starts at `HR`. If the pattern requires a department prefix,
  `Employee ID IS 483921` can instead match `IS 483921` after the space.
  The same retry lets `Ticket #483921` match a value that requires the
  leading `#`. Each possible separator must fit within `:max_gap`.
- Only the value (or the selected capture within it) goes to validation
  callbacks and replacement operators.
  The label stays visible. With `explain: true`, inspect
  `result.explanation.metadata.context_label` on an analyzer result for
  the configured alias. Ordinary score thresholds and allow lists still apply.

Choose specific labels. A generic alias like `ID` can also match the end of
`Order ID`. Unlabeled values and values on the next line stay visible to
this rule. Use a separate definition for an unambiguous reserved format.
For structured records, prefer a [field policy](structured-redaction.md#field-policies)
when the key identifies the value.

Omitting `:context_policy` keeps the existing
[nearby-word behavior](context-enhancement.md#context-requirements).
Request-level context words can affect scoring but cannot supply a missing label.

## Custom rules with stable profiles

Fast, Efficient, Balanced and Accurate accept per-call `:recognizers` in
`Obscura.analyze/2`, `Obscura.analyze_many/2` and `Obscura.redact/2`.
Custom modules and patterns run alongside the profile's detectors on the
original text. Their matches use the same byte offsets and
[conflict resolution](#conflict-resolution). Reusing a prepared runtime
does not carry a rule into the next call.

Suppose your application reserves numbers like `AB-24-10293` for accounts.
To keep Friday visible, remove `:date_time` from the profile's entity list
and add `:account`. This example assumes you have
[installed Efficient](efficient.md#install-once-prepare-at-startup).

```elixir
{:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)
{:ok, profile} = Obscura.Profile.fetch(:efficient)

account =
  Obscura.Recognizer.PatternDefinition.new!(
    name: :internal_account,
    entity: :account,
    patterns: [%{name: :account_id, regex: ~r/\bAB-[0-9]{2}-[0-9]{5}\b/, score: 0.99}]
  )

{:ok, result} =
  Obscura.redact("Please call about AB-24-10293 on Friday.",
    profile: runtime,
    entities: [:account | List.delete(profile.supported_entities, :date_time)],
    recognizers: [account],
    operators: %{account: %{type: :replace, value: "[ACCOUNT]"}}
  )

"Please call about [ACCOUNT] on Friday." = result.text
[%{entity: :account}] = result.items
```

Include each new entity in `:entities`. Supplying that option selects the
entire set of types to scan. A rule that extends an existing type, such as
`:phone` for internal extensions, runs whenever that type is selected.
Give each pattern definition a distinct name. The registry keeps the first
definition per name and the first registration per module.

If other identifiers share your account format, use a
[field policy](structured-redaction.md#field-policies) when the field is known.

## Pattern Validation And Invalidation

`Obscura.Recognizer.PatternDefinition` supports Presidio-inspired validation hooks:

- `validate` can accept a match with `true`, `:ok`, `:valid`, `{:ok, metadata}`, `{:score, score}`, or `{:ok, score, metadata}`.
- `validate` can reject a match with `false`, `:invalid`, or unsupported return values.
- `invalidate` can reject a match with `true`, `:invalid`, `{:invalid, metadata}`, or `{:error, reason}`.
- A pattern can set `invalid_score` to keep an invalid low-confidence result instead of dropping it.

Pattern maps may also include:

- `requires_context: true`
- `context_min_score: 0.55`
- `weak: true`

Context-required results are emitted as candidates but dropped after context enhancement unless a nearby context word matched. This supports weak patterns such as ZIP-like numbers without treating every five-digit number as PII.

## Conflict Resolution

Postal templates determine coverage separately from the bytes an operator
may read. The scanner can require protection across up to 24 continuation
lines. It considers at most 2,048 bytes of each line and 256 bytes of
intervening whitespace for field ownership. Excess text on a recognized
line receives coverage only.

A street reader can receive one numbered street, an optional unit and
one locality. The same grammar checks inline and wrapped candidates and
determines which components belong to a street during overlap resolution.
After a comma, the grammar accepts a two-letter uppercase region code,
a US state name or District of Columbia. Unrecognized regions can still
be protected without becoming part of a reversible street token.

For example, a split house number and street can require
redaction even when the street parser cannot verify a single field.
In this case a custom operator receives no raw value and a reversible
vault cannot restore the ambiguous text. Selecting only `:location`
still protects the city in `Address: 42 Oak Street; Apt 4B, Denver`.

In a postal contact block, a person callback can receive the name at the
start of the first line. A passport number in another column stays out of
that callback. Likewise, a street callback receives only `42 Oak Street`
from `Postal address: 42 Oak Street - Door code 81726`. Other recognized
fields keep their configured operators. Any remaining protected bytes
receive an irreversible replacement.

The contact block rule can also match a Markdown form above a numbered
list. In an ambiguous block, it preserves recognized field labels at
the start of a line. For example, `**Name:** Alex` becomes
`**Name:** [REDACTED]`. Unknown keys such as `**Alex Jones:**` stay
protected. Separate values may appear as multiple mixed street results.
These results never authorize a street callback, visible mask suffix or
reversible token. Blocks over 2,048 bytes or with more than 24 resulting
ranges keep the original protection.

A standalone postcode anchors the city from the end of an address.
In `42 Oak Street, Unit 12345, Denver, 80203`, a location reader receives
only `Denver`. Ambiguous locality cells such as `ID 83702` remain protected
under a location-only filter. A postal line after an unfamiliar building
or wing can confirm coverage of the intervening lines without extending
the street reader.

A titled or billing name uses the same field boundaries as a postal
contact. A separate passcode stays out of the name token. If two complete
lines could be either a compound name or adjacent fields, the recognizer
protects the capture without sending it to a raw reader.

Before applying a conflict policy, the analyzer checks for a model that
labels an entire address line as a location. It drops that model match
only when the address rule covers the identical range and the location
rule finds a separate location after the postal address within the line.
For `Address: 123 Oak Street | Where: Denver`, the location operator then
receives just `Denver`. This normalization also applies to `:none`.

Analyzer conflict resolution is now closer to Presidio's duplicate/contained-span behavior:

- exact duplicate spans are removed
- contained lower-score same-entity spans are removed
- nested different-entity spans are preserved by default
- `:aggressive` or `:prefer_longer` selects the longest non-overlapping candidates
- `:prefer_higher_confidence` keeps the highest-confidence non-overlapping candidates

By default, `redact/2` keeps accepted candidates until it can check the
operators for each group of overlapping spans. A mask on a separate phone
number has no effect on a person and an email that overlap. The same rules
apply to string leaves in structured data.

For mixed operators, the anonymizer considers all the original detections
covering each interval between consecutive span boundaries. It decides
which operators can access that interval before applying a conflict policy
to the remaining candidates. It rejoins adjacent intervals assigned to the
same detection before checking whether a callback or hash has a whole value.
Splitting a span cannot create a new suffix that a mask may reveal.

An explicit `:redact` protects its entire range before the anonymizer
selects winners, even with an explicit conflict policy. For example, if
an address contains an SSN marked for deletion, only the remaining address
text can enter the vault. Restoring the token cannot recover the SSN.
Overlapping deletions are combined.

The anonymizer also protects hashes, entity-specific replacements and
masks before choosing winners. For example, with a default vault operator
and `us_ssn: %{type: :hash}`, the vault receives only the address text
outside the SSN. Restoring the address leaves the SSN hash in place.
A custom callback cannot receive the protected bytes either. When two
masks overlap, the smaller `keep_last` takes precedence on the overlap.

The default placeholder protects a separate identifier contained in a
broader detection. With only `street_address: %{type: :pseudonymize}`,
restoring the address in `Address: 123 Oak Street | SSN: 123-45-6789`
produces `Address: 123 Oak Street | SSN: [REDACTED]`. If a contact name
starts on an address line and continues on the next line, the placeholder
covers the entire detected name. An address token or partial mask cannot
retain the first name. For other crossing spans, the default placeholder
fills the uncovered portion.

A domain match inside a configured email or URL can be part of the same
identifier. For example, `Alice.Smith` in `Alice.Smith@example.com` looks
like a domain. A default mask or hash leaves the whole email available
to its pseudonym operator, so distinct usernames get distinct tokens.
When a street address is pseudonymized, a default placeholder, mask or
hash keeps the city with the street address. For example, restoring the
address in `Address: 123 Oak Street, Denver | Birthplace: Toronto` with
the default placeholder recovers Denver and leaves Toronto redacted.
The street address can include a unit such as `Apt #4` or `Suite #405`,
a city wrapped after a comma, a state and a five-digit ZIP or ZIP+4.
Blank lines, `City:` or `City=` labels and annotations such as
`Denver (ZIP: 80202)` can continue an address. A person detection that
exactly matches the unit label, such as `P.O. Box`, stays under the
configured address operator unless the caller specifies a person
operator or the match is marked for deletion.
For example, a street address token for `123 Oak Street, Denver, CO 80202`
restores the state and ZIP even if a location rule also matched `CO 80202`.
The default vault and default callback receive no part of that address.
The same separation applies to detected locations in nearby prose,
including a sentence that begins on the address line.
The location rule recognizes `Birthplace`, `Country` and `Destination`
fields after a pipe, semicolon or comma.
An explicit domain or location operator still applies, and deletions
retain priority.

If a location inside a configured address extends past the recognized
postal components, the anonymizer looks for a label or phrase immediately
before the location, such as `Birthplace:` or `grew up in`. Punctuation
in a unit such as `Fl. 2` or `Unit: 1` carries no such permission.
When the fallback would expose a
suffix or send the location to a callback or vault, the anonymizer uses
`[REDACTED]` for the uncertain location. That part cannot be restored.

If a street address contains a separately tokenized SSN, the address
vault receives only the surrounding text. This also applies when the SSN
inherits its vault from the default operator. A custom operator on the SSN
receives the whole SSN and its output stays in place when the address is
restored. In the reverse case, an address callback never receives a nested
SSN assigned to a vault.

An enclosing partial mask cannot reveal a tokenized SSN's last digits.
When an SSN after the postal address has its own custom operator, the
callback receives the complete SSN and the partial address mask stops
before it. If a mask blocks a callback on overlapping bytes, it hides
the suffix as well.
When a mask crosses a token boundary and neither span contains the other,
the mask hides its full range and the token covers the rest.

If two different vaults or two different callback configurations still
claim the same bytes after nested fields and protected ranges are separated,
the anonymizer returns `:overlapping_spans` before writing any tokens or
invoking any callbacks for that string. This can happen with identical
ranges or two crossing ranges, even with an explicit winner policy.

When the anonymizer splits a span around protected bytes, it handles the
remaining pieces as follows.

- Pseudonymization can produce separate tokens before and after the protected range.
- A mask ending at a cut hides its entire prefix so `keep_last` cannot
  reveal a new suffix. Only the piece ending at the original boundary
  keeps that setting.
- Hashes and custom callbacks require the original value. The anonymizer
  replaces their cut pieces with `[REDACTED]` without invoking the operator.

When a group uses only `:replace` and `:redact`, the anonymizer covers the
union of its byte ranges. Detections covering `[0, 6)` and `[4, 8)` produce
one replacement covering `[0, 8)`. An enclosing span keeps its operator.
Crossing spans that include a deletion are deleted together. Crossing
replacements of different types use the entity `:redacted`. The anonymizer
uses its configured placeholder, then the default placeholder, then
`[REDACTED]` if neither operator is a replacement. Adjacent spans remain
separate by default.

After isolating protected ranges, the default policy for masks, hashes, pseudonyms
and custom operators keeps an enclosing span intact. A domain inside a name
cannot shorten the name mask. If no single span covers the group, structured
identifiers such as emails take priority, then longer spans win. Selected
operators receive their original spans.

The anonymizer covers any remaining bytes in that group separately, using
the default placeholder or `[REDACTED]`. It deletes those bytes if the group
includes a deletion. If all spans share one pseudonymization configuration,
the remaining bytes get their own vault tokens so the text can be restored.
The `keep_last` setting still applies to the original mask range.

Conflict policies select which detections receive operators. Every span
accepted after entity, score and allow-list filtering contributes its
source range to coverage. The anonymizer fills any gaps left after
selection with irreversible `[REDACTED]` replacements. For example,
if the higher-confidence domain wins over a URL in `https://example.com`,
the URL prefix is replaced separately. Earlier versions left that prefix
visible under `:prefer_higher_confidence`.

If `:none`, `false` or `:presidio_like`
leaves overlapping spans, the anonymizer merges full replacements and
deletions as above. For unresolved groups involving other operators, it
returns an `Obscura.Anonymizer.Error` with reason `:overlapping_spans`
before applying any operators to that string.

Pass complete `analyze/2` or `analyze_many/2` results to `anonymize/3`.
Surviving results carry the coverage ranges of discarded candidates.
Plain input maps protect only the supplied spans.

## Deny Lists

Deny lists turn configured values into recognizer results:

```elixir
Obscura.analyze("Project ORCHID",
  entities: [:project_codename],
  deny_lists: [
    %{entity: :project_codename, values: ["orchid"], case_sensitive: false}
  ]
)
```

Deny lists are intended for known secrets, project codenames, tenant-specific identifiers, or values supplied by application configuration.

## Allow Lists

Allow lists remove known-safe values after recognition:

```elixir
Obscura.analyze("support@example.com jane@example.com",
  entities: [:email],
  allow_list: [%{entity: :email, values: ["support@example.com"]}]
)
```

Allow list entries may contain literal values or patterns, scoped by entity when needed.
