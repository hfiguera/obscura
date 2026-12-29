# Hybrid location coverage

Balanced and Accurate recovered the same 12 previously protected bytes
identified by the [v0.3.0 assessment](../release_candidate/README.md).
Both now cover 12 of the 29 bytes in that location annotation. The house
number and locality remain outside the model match. Protecting the rest
would require separate evidence for those fields.

## What changed

A low-confidence `LOC` prediction had relied on matching `in` inside a
word. Restoring substring matching would also admit unrelated contexts.
The [postal check](../../docs/context-enhancement.md) instead requires
a house number, a name-shaped model span and a comma followed by a unit
or locality on the same line. Only an otherwise unmatched hybrid `LOC`
that already passed the model threshold is eligible. Its score and byte
range stay unchanged. A location operator receives only the model span.

The analyzer also checks explicitly allowed NER locations against the
source range when the result omits text. The comparison does not populate
the returned text field. Property tests cover score and offset preservation,
Unicode names, unrelated identifiers and callback isolation. Separate
examples exercise allow lists, token limits, label policy and batch inputs.

## Release sample replay

We used the previously reported failure for diagnosis, including its postal
layout and formatting. This is a regression check. A new blind decision
requires a different sample. The original frozen evidence remains unchanged.

We reran v0.2.0 (`95c0290`), PR #51 main (`72bd99f`) and this change
(`538691f`) on 1,024 documents using the same model caches and the locked
dependencies for each revision. The tag and main reproduced the original
aggregate results. No profile lost a previously protected annotated byte
against either reference. Fast and Efficient returned the same detections
and replacement ranges as main in every document.

| Metric per hybrid profile | PR #51 main | This change |
| --- | ---: | ---: |
| Documents changed relative to main | — | 1 |
| Newly exposed bytes vs v0.2.0 | 12 | 0 |
| Uncovered annotated bytes | 25,372 | 25,360 |
| Fully protected / partially protected / exposed spans | 1,996 / 316 / 1,815 | 1,996 / 317 / 1,814 |
| Bytes replaced outside annotations | 3,813 | 3,813 |
| Exact matches / mapped predictions | 1,887 / 2,586 | 1,887 / 2,587 |
| Strict precision | 72.97% | 72.94% |
| Strict recall | 70.41% | 70.41% |
| Strict F1 | 71.67% | 71.65% |

Strict scoring penalizes the recovered prediction because it covers only
part of the annotated address. Both hybrids still exceed the original
outside-label budget by 34 bytes. Fast's date/time precision remains a
separate release concern.

To reproduce the replay, follow the [sample preparation instructions](../release_candidate/README.md#reproduce).
Run the same `eval/release_candidate/run.exs` from each checkout on the
verified sample. For each profile call `compare(rows, before, after)` in
[score.py](../release_candidate/score.py) with the decoded sample and
the corresponding profile arrays. The original CLI pins the revisions
used for PR #51. Keep per-document data local.

## Development benchmarks

Both the detection error benchmark and the separate public redaction and
precision run reproduced the previous profile results across the three
development sets. The baseline reports came from `7af1853`. PR #51 only
added evaluation material. We checked the same selection hashes, model
revisions and backend metadata. Each profile processed 2,648 documents,
7,378 supported annotations and 8,933 total annotations.

| Profile | Default strict precision | Default recall | Eight-label precision | Fully covered spans | Uncovered bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 85.32% | 47.41% | 88.48% | 3,727 | 64,376 |
| Efficient | 72.06% | 62.61% | 67.76% | 5,569 | 45,255 |
| Balanced | 79.11% | 69.79% | 78.66% | 5,804 | 40,937 |
| Accurate | 78.99% | 70.05% | 78.47% | 5,823 | 40,724 |

See the [benchmark instructions](README.md#reproduce) for both commands.
The development sets did not exercise the reported loss.

## Privacy and validation

All 3,224 operator cases and 1,408 generated holdout cases passed.
The [historical check](../independent_privacy/README.md) found no loss of
protected bytes in 512 documents against either of its references. Its 256
probes passed. There were zero regressions in 24,576 differential cases
and all 11,008 callback isolation checks passed.

A clean checkout passed `mix ci.base` including 1,150 ExUnit checks with
spaCy. The suite without spaCy passed 1,144 checks. The 17 optional
model tests and three real-model smoke evaluations passed separately.
Security tests passed at seeds 101, 202 and 303.

## Latency

We alternated main and the candidate with one caller, 32 warm-up inputs
and the same 192-document workload on an Apple M4 Max. Each Fast run
measured 7,680 calls and each Efficient run measured 960. Balanced and
Accurate measured 192 per run on Emily GPU with fallback disabled. We
repeated both GPU comparisons after Balanced p50 rose 6.4% in the first
four pairs. The medians below include every run.

| Profile | Pairs | p50 before → after | p50 change | p95 before → after | p95 change |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 4 | 115.5 → 115 µs | −0.4% | 525 → 522.5 µs | −0.5% |
| Efficient | 4 | 417 → 407.5 µs | −2.3% | 2,060 → 1,958.5 µs | −4.9% |
| Balanced | 8 | 23.94 → 24.99 ms | +4.4% | 37.55 → 33.37 ms | −11.1% |
| Accurate | 8 | 46.19 → 47.59 ms | +3.0% | 72.58 → 67.06 ms | −7.6% |

No median p95 exceeded the 10% regression threshold. The candidate's
Balanced p95 ranged from 27.78 to 44.31 ms and Accurate p95 from 55.01
to 82.66 ms. Given this variation, the lower p95 medians cannot establish
a speedup. Run `mix run eval/redaction_coverage/performance.exs PROFILE 1 OUTPUT`
on both checkouts with the same offline models to repeat the comparison.
