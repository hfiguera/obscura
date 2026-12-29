# IPv4 sentence boundaries

A period after a fourth octet used to disqualify the entire address.
For example, Fast left `Host 192.0.2.1.` intact. It now returns
`Host [IP_ADDRESS].` The period stays outside the match and the value
passed to an IP operator.

The [recognizer](../../lib/obscura/recognizer/ip_address.ex) keeps the
existing match path for compact text, ports and CIDR suffixes. A second
path accepts a standalone address before a period at the end of input
or before whitespace or a closing delimiter. It still uses the same
address validator. A fifth octet or a following domain label cannot
trigger that path.

## Replay of the PR #55 finding

We scanned the [original sample](../generalization/manifest.json) with
the IP recognizer on PR #56 (`fdd99ae`) and this change (`5994fca`).
Of 2,880 inputs, 83 changed, all on Gretel. The new matches exactly
covered 84 annotated IP addresses. The recognizer lost no matches.

| IP recognizer on Gretel | PR #56 | Candidate |
| --- | ---: | ---: |
| Exact matches / predictions | 253 / 258 | 337 / 342 |
| Precision | 98.06% | 98.54% |
| Recall over 338 IP annotations | 74.85% | 99.70% |
| Predictions without an exact label and span match | 5 | 5 |

On the tokenized Urchade sample both versions missed all 12 IP labels.
Neither produced IP matches on the paired probes or negative controls.

We replayed default public analysis and redaction on both revisions for
all 83 changed documents. **Each** of Fast, Efficient, Balanced and
Accurate went from 23 to 107 exact and fully covered IP addresses on
those documents. Each protected 1,114 more annotated bytes, with zero
newly exposed bytes and no growth in replacement outside annotations.
All 84 sentence periods survived. Six additional synthetic punctuation
examples passed on all four profiles.

These results include the only nine-byte IP annotation in the sample.
The [original audit](../generalization/README.md#loss-investigation-after-scoring)
compared against v0.2.0, where date detection incidentally covered six
bytes of that address on Fast and Efficient. This comparison uses PR #56,
where all nine bytes were readable.

This replay is regression evidence. It leaves the original audit and
[release review](../release_governance/README.md) intact. The hybrid
context finding still needs assessment. A release decision for changed
code requires a fresh independent evaluation.

## Development benchmark

The [detection error benchmark](README.md) uses 2,648 documents and
8,933 annotations per profile. The baseline is the recorded PR #55
development run on `9eba24a`. Application code, dependencies and both
benchmark runners were unchanged through `fdd99ae`.

Each profile improved from 39 to 42 exact matches across 43 IP
annotations. IP precision rose from 68.42% (39/57) to 70.00% (42/60).
Recall rose from 90.70% to 97.67%. The three new matches were in
Nemotron. One IP annotation remained exposed, and 18 IP predictions
still overlapped annotations without matching them exactly.

| Profile | All exact matches | Predictions | Fully protected annotations | Additional annotated bytes protected | Outside bytes, unchanged |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 3,498 → 3,501 | 4,100 → 4,103 | 3,727 → 3,730 | 40 | 520 |
| Efficient | 4,619 → 4,622 | 6,410 → 6,412 | 5,569 → 5,571 | 26 | 2,113 |
| Balanced | 5,149 → 5,152 | 6,509 → 6,512 | 5,804 → 5,807 | 40 | 2,516 |
| Accurate | 5,168 → 5,171 | 6,543 → 6,546 | 5,823 → 5,826 | 40 | 2,516 |

Efficient had already covered one 14-byte address as a person. The
deterministic IP match now wins that exact span. Exact person detections
were unchanged. With an explicit IP deletion and a custom person
operator, the callback previously received the address. We verified
that deletion now prevents the read. The
[regression test](../../test/obscura/recognizer/ip_address_test.exs)
recreates the collision with a synthetic higher-scoring person match.

The separate public redaction and eight-label precision run confirmed
the coverage totals and improved precision in every profile. The
operator checks passed for all 108 supplied cases and all 779 cases per
profile. Each profile passed 352 generated privacy cases. On the separate
512-document privacy sample, the aggregate results matched PR #55.
No protected annotated bytes were lost against either historical
reference, and all 256 isolation probes passed.

## Latency

We alternated `fdd99ae` and `5994fca` in four pairs per profile on an
Apple M4 Max with six BEAM schedulers, one caller and no competing model
jobs. Each run used 32 warm-up documents followed by the same 192-document
workload. Fast processed 7,680 requests per run, Efficient 960 and each
Emily GPU profile 192. Values below are medians across runs.

| Profile | p50 (µs) | p95 (µs) | p95 change | Requests/s |
| --- | ---: | ---: | ---: | ---: |
| Fast | 118.5 → 116 | 549 → 548.5 | −0.09% | 5,063.83 → 5,116.50 |
| Efficient | 414.5 → 411 | 2,034 → 2,011.5 | −1.11% | 1,499.83 → 1,511.56 |
| Balanced | 19,321.5 → 19,311.5 | 22,826 → 23,771.5 | +4.14% | 51.08 → 50.61 |
| Accurate | 38,332 → 38,227 | 46,561.5 → 48,825.5 | +4.86% | 28.64 → 28.09 |

Neither GPU profile was consistently slower. Each had two higher and
two lower p95 measurements across the four pairs. No median p95 increase
crossed the 10% review threshold. These local measurements leave the
cause of the small differences uncertain.
## Reproduction

Use the [offline setup](../generalization/REPRODUCE.md) for both revisions
and rebuild the original sample with `freeze.py`. Keep individual text
and per-document results in a private temporary directory.

1. In each checkout, read each sample row in order and collect
   `{byte_start, byte_end}` for every result of
   `Obscura.Recognizer.IPAddress.analyze(text, [])`. Count exact matches
   against `ip_address` annotations separately for each source. Compare
   ordered lists per document before selecting any changed rows.
2. For those rows only, run [ReleaseSample.run/2](../release_candidate/sample.exs)
   on both revisions with the same input and its SHA-256 digest. Use
   [compare](../release_candidate/score.py) per profile for replacement
   gains, losses and outside counts. For each new IP range, check the
   exact prediction and full replacement, excluding the next byte.
   Check `Host 192.0.2.1` separately with a final period before end of
   input, another sentence, CRLF, a closing double quotation mark, a
   closing parenthesis or a nonbreaking space.
3. Run both [development commands](README.md#reproduce) on all profiles.
   Use one caller for [latency](../redaction_coverage/performance.exs)
   and alternate the first revision in each pair. Keep the machine free
   of other evaluation jobs during timing.
