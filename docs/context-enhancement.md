# Context Enhancement

Context enhancement raises recognizer scores when configured words appear near a detected span. It does not create detections by itself and it does not claim Presidio score compatibility.

The current implementation is Presidio-inspired: Obscura builds dependency-light NLP artifacts once for the input string, then context scoring uses token offsets and normalized tokens instead of only raw substring windows.

## Usage

```elixir
Obscura.analyze("Phone 202-555-0188",
  entities: [:phone],
  profile: :context,
  context: ["phone"],
  explain: true
)
```

When context matches, the result score is boosted and clamped to `1.0`. Explanations record:

- `original_score`
- `context_words`
- `score_context_delta`

## NLP Artifacts

`Obscura.NLP.Artifacts` exposes:

- `tokens`
- `token_offsets`
- `normalized_tokens`
- `lemmas`
- `keywords`

The default artifact builder is deterministic and dependency-free. Lemmas currently equal normalized tokens; the field exists so future optional NLP engines can provide stronger language-specific normalization without changing analyzer contracts.

## Token Matching Options

Analyzer options now include:

- `:context_prefix_count`, default `5`
- `:context_suffix_count`, default `5`
- `:context_match`, default `:whole_word`
- `:context_min_score`, default `0.4`

Whole-word matching compares normalized context terms against surrounding token terms. `context_match: :substring` remains available for compatibility, but whole-word matching is preferred because it avoids accidental boosts such as matching `one` inside `phone`.

Whole-word matching never falls back to substring matching. It respects the
prefix and suffix token limits and excludes the detected span itself. Phrases
must match ordered, contiguous tokens entirely before or entirely after the
span; `gift X1 card` does not provide `gift card` context for `X1`.

Balanced and Accurate can also use postal structure for a model location
that needs context. For example, in `28 Cedar Mews, Boston` the house number
and locality can confirm a model prediction of `Cedar Mews`. The number,
unit or locality must be on the same line. This check preserves the model
score and source span. It records `context_source: :postal_layout` and
does not grant a location operator access to neighboring fields.

The same profiles can use a unit and house number before a recognized
street, as in `3/18 Willow Road, Denver`. A unit and a street before a
locality can confirm a location prediction of `West Haven` in
`Apt. 16, Briar Lane, West Haven`. Each prediction owns only its own
bytes. Other address components need separate detections.

A model facility prediction can also qualify as a location when a
preposition leads directly into a named transit stop. In
`Wait near the Lakeside Bus Station.`, the new rule keeps `the` and
the period outside the location, checks the allow list on the resulting
name and records `context_source: :transit_layout`. The name of a
hospital or a company alone supplies no such evidence.

These additional checks apply to the default whole-word mode after
ordinary context matching finds no cue. They preserve the existing
model thresholds and scores. They cannot recover a place the model
never proposed.

### Clinical admissions

Balanced and Accurate can use a statement of inpatient admission to
confirm the named care provider as an organization. For example, in
`She was admitted to Mercy Hospital for treatment.`, only
`Mercy Hospital` qualifies. A visit, directions, an invoice or the word
`Hospital` alone cannot trigger this rule.

The rule requires an existing primary model prediction of a facility
(`FAC`) or organization (`ORG`) above its own label threshold. It
recognizes a limited set of English, Portuguese and Spanish admission
phrases immediately before a named hospital, clinic or medical center
on the same line. It preserves the original model label, score and
offsets and records `context_source: :clinical_admission`. It uses the
whole-word mode and respects the prefix token limit. Custom context
policies for NER, locations or organizations take precedence.

The organization operator can receive the provider name. An
overlapping secondary location prediction can still require irreversible
replacement, but cannot give a location callback or vault access to the
name. Request `:organization` to protect providers with this rule.
It cannot recover a name the model missed.

### Context requirements

For custom patterns that need an explicit preceding label, use
[required labels](recognizers.md#requiring-a-label). The definition checks
the original text before validation. A value without a matching label never
enters the scoring stage, even if the request supplies extra context words.

Weak pattern recognizers can set `metadata.requires_context` through `Obscura.Recognizer.PatternDefinition`. Such results are dropped unless context enhancement records `metadata.context_matched == true`.

Model-backed recognizers can use the same gate. In the explicit
`:hybrid_ner_org` profile, organization predictions below the configured
context-gate score require nearby organization context such as employment or
company wording. This reduces noisy organization false positives while keeping
high-confidence organization spans available for the opt-in profile.

## Context Policies

Recognizer-level context policies run before global context enhancement. They
can attach context words, require context for low-score spans, lower weak
scores, or reject spans below a threshold.

Example:

```elixir
Obscura.analyze(text,
  entities: [:organization],
  profile: :hybrid_ner_org,
  context_policies: %{
    organization: %{
      context_words: ["company", "employer", "works at"],
      require_context_below: 0.95,
      min_score: 0.85
    }
  }
)
```

Policy keys can be an entity, a recognizer, or `{recognizer, entity}`. Supported policy fields are:

- `:context_words`
- `:min_score`
- `:require_context_below`
- `:lower_below`
- `:low_score_multiplier`
- `:reject_below`

The policy action is recorded in result metadata under `:context_policy` and
related threshold/delta keys. Policy rejection uses the existing
`requires_context` metadata path, so rejected spans are removed by the internal
context acceptance step.

## Built-In Context

Some built-ins include conservative context words in metadata, such as phone and credit-card terms. Callers can add request-specific context with the `:context` analyzer option.

## Fixture Contract

Context fixtures compare baseline and context-enhanced texts. They assert that:

- the context score is higher than the baseline score
- the score stays at or below `1.0`
- matched context words are recorded
- raw PII is not written to generated reports

Context is a scoring aid only. It is not NER, semantic classification, or a remote model call.
