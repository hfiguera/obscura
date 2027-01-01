# Business identifier context

In this synthetic application, employee IDs, customer IDs and numeric
account numbers share a six-digit format. Order and ticket numbers can
have the same digits. A separate reserved account format (`AB-24-10293`)
needs no label. The [cases and rules](cases.exs) are local to this
evaluation. Obscura enables none of these identifiers by default.

## Results

We ran 50 hand-written examples with each of Fast, Efficient, Balanced and
Accurate. The same 25 examples contain 30 annotations per run. The other
25 examples are controls with no intended redactions. We compared nearby
words (`requires_context: true` on 0.5.3, commit `f48c731`) with
[required labels](../../docs/recognizers.md#requiring-a-label) on this branch.
The aliases, value patterns and requested entities are identical. All four
prepared profiles returned the same counts.

| Per profile | Nearby words | Required labels |
| --- | ---: | ---: |
| Exact matches | 30 | 30 |
| Extra predictions | 26 | 0 |
| Precision | 53.57% | 100% |
| Recall | 100% | 100% |
| F1 | 69.77% | 100% |
| F2 | 85.23% | 100% |
| Identifiers fully covered | 30 | 30 |
| Replaced bytes outside annotations | 108 | 0 |
| Controls changed | 11 | 0 |

An exact match needs the entity and both UTF-8 byte offsets from
`Obscura.analyze/2`. Each annotation counts once. Multiple predictions
can compete for the same bytes, so we also measure the union of replaced
source ranges from `Obscura.redact/2`. For example, both rules hid the
employee ID in `Employee ID: 483921, order: 672184`. Only the nearby-word
rule also hid the order. The regression tests check the final text.

These cases define the intended behavior. They do not estimate accuracy
on unseen records. In particular, this application deliberately leaves
unlabeled six-digit values visible. Check that assumption with your data.

## Replay

Run from the repository root with test dependencies installed.

```sh
MIX_ENV=test mix run eval/business_identifiers/run.exs nearby fast
MIX_ENV=test mix run eval/business_identifiers/run.exs label fast
MIX_ENV=test mix test test/obscura/eval/business_identifiers_test.exs
```

For other profiles, replace `fast` with `efficient`, `balanced` or `accurate`.
Preparation is offline and requires the corresponding cached assets.
See [Efficient](../../docs/efficient.md) and
[Balanced and Accurate](../../docs/hybrid-setup.md). We used
`OBSCURA_REAL_MODEL_BACKEND=emily` on Apple Silicon. For EXLA, set
`OBSCURA_REAL_MODEL=1` and install its dependencies first.

Only the custom entities are requested, so the runs check profile integration
and skip unrelated model predictions. After two warmup passes and one
scoring pass, the runner times ten redaction passes. In one local run
(Elixir 1.20.5, OTP 29), p95 across profiles ranged from 79 to 86 µs
with nearby words and 34 to 37 µs with labels. These short examples reject
many candidates early. Each alias adds a scan, so benchmark longer documents
and larger label lists separately. Preparation is outside the timer.
