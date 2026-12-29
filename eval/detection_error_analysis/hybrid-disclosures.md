# Hybrid location disclosures

The [original audit](../generalization/README.md#loss-investigation-after-scoring)
found 89 newly readable bytes in the same four documents on Balanced and
Accurate. We compared PR #57 main (`93feff9`) with `4a1e2d0` and examined
two separate questions. What can the recipient read after default redaction?
What can a custom location operator read during redaction?

## Why the four cases differ

The model had already proposed each span. Repeating the comparison with
`context_match: :substring` let incidental text confirm those predictions.
For example, the old matcher could use `in` inside an unrelated word,
or a cue inside the facility name itself.

- **Street name.** The address had a unit and house number separated by
  a slash, a recognized street suffix and a locality. A plural heading
  had previously supplied an accidental singular context match. The
  address structure provides evidence even without the heading.
- **Locality.** A unit and street immediately before the place name
  corroborate the model prediction. Only the locality belongs to this
  prediction. A recipient can still see the unit and street.
- **Transit station.** A preposition leads into a named transport
  facility. Substring matching also gave the location operator a
  four-byte article and space. The new check excludes the article and
  rechecks the allow list on the shorter span.
- **Hospital.** The document names an institution in a medical and
  insurance context. The annotation maps to `other`. The name supplies
  no independent evidence of someone's whereabouts. Substring matching
  both concealed the institution and gave the entire name to a location
  operator. The new rules leave this case open.

The [context rules](../../docs/context-enhancement.md) apply only to
primary hybrid predictions that need context and lack a whole-word cue.
They preserve model scores, thresholds and caller policies. The
[property tests](../../test/obscura/profile/hybrid_location_test.exs)
inject model predictions to check the rules independently of inference.

A broader facility rule also recognized street names after ordinary
house numbers. In two development documents default replacement already
covered the street, but a custom location operator could then read 10
or 14 bytes of it. A third case covered part of a street under the wrong
type. We rejected that rule. The new facility check for streets requires
a separate unit number as well as a house number, street suffix and
locality. A domain name cannot stand in for the locality.

## Replay against main

Both hybrid profiles recovered **61 of the original 89 bytes**. Counts
below are per profile. The two addresses had additional gaps before
the context change. Each still has a readable portion.

| Original finding | Annotated bytes | Protected on main | Protected on candidate | Newly confirmed location input |
| --- | ---: | ---: | ---: | --- |
| Gretel street | 27 | 6 | 19 | 13-byte street name |
| Gretel locality | 43 | 0 | 21 | 21-byte locality |
| Urchade station | 27 | 0 | 27 | 27-byte name |
| Urchade institution | 28 | 0 | 0 | None |

Across [all 2,880 inputs](../generalization/manifest.json), each hybrid
changed five documents. Two additional transit names gained complete,
exact coverage of 22 and 27 bytes. In total, each hybrid protected
**110 more annotated bytes**, exposed zero previously protected bytes
and replaced zero additional bytes outside annotations. Fast and
Efficient returned identical predictions and replacement ranges to
main. The paired examples and negative controls were unchanged.

| Source and profile | Exact / predicted, eight labels | Precision | Recall | Full / partial / exposed, all labels |
| --- | ---: | ---: | ---: | ---: |
| Gretel, each hybrid | 3,959/5,202 → 3,959/5,204 | 76.105% → 76.076% | 73.793% unchanged | 4,168 / 508 / 3,615 → 4,168 / 509 / 3,614 |
| Urchade, Balanced | 730/1,970 → 733/1,973 | 37.056% → 37.152% | 31.781% → 31.911% | 915 / 410 / 2,951 → 918 / 410 / 2,948 |
| Urchade, Accurate | 730/1,971 → 733/1,974 | 37.037% → 37.133% | 31.781% → 31.911% | 915 / 410 / 2,951 → 918 / 410 / 2,948 |

The two partial matches fail the Gretel precision comparison on both
hybrids. The scorer expects the entire address. Expanding either span
would let a location operator read unverified neighboring fields.
On Urchade, exact location matches rose from 139 to 142 on both profiles.

## How far does the improvement extend?

In the separate [512-document privacy sample](../independent_privacy/README.md),
each hybrid fully protected 893 annotations, up from 892. A direct
comparison of replacement ranges with main found one changed document
per hybrid. A 21-byte transit location went from exposed to fully
protected. Neither hybrid lost annotated bytes or increased replacement
outside labels. All four profiles passed the checks against both
historical references and all 256 isolation probes.

We also tried 64 authored examples with the real models. Both hybrids
gave the same results. Each cell counts targets out of 16.

| Target | Exact location detections | Fully replaced targets |
| --- | ---: | ---: |
| Street after unit/house | 0 → 0 | 0 → 0 |
| Locality after unit and street | 14 → 14 | 14 → 14 |
| Transit stop | 0 → 16 | 0 → 16 |
| Organization | 0 → 0 | 16 → 16 |

Before context filtering, the shared primary recognizer returned no
overlapping prediction for the 16 street names or two missed localities.
It proposed all 16 transit names as facilities requiring context and
all 16 organizations as organizations. The strongest evidence of a
broader improvement is for transit names. The postal examples show
why an address can still be readable even with the new context rules.

## Development and privacy controls

The [detection error benchmark](README.md) and separate public redaction
and precision benchmark reproduced every dataset's results from PR #57
on all four profiles. The archived baseline is `5994fca`. Application
code, dependencies and runners are identical through `93feff9`. We
checked dataset selections and runtime metadata, including Emily GPU
execution without fallback. Each profile processed 2,648 documents and
8,933 annotations.

| Profile | Exact / predicted | Recall over 7,378 supported labels | Fully covered | Uncovered bytes | Outside bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 3,501 / 4,103 | 47.45% | 3,730 | 64,336 | 520 |
| Efficient | 4,622 / 6,412 | 62.65% | 5,571 | 45,229 | 2,113 |
| Balanced | 5,152 / 6,512 | 69.83% | 5,807 | 40,897 | 2,516 |
| Accurate | 5,171 / 6,546 | 70.09% | 5,826 | 40,684 | 2,516 |

We verified that neither hybrid grants a location operator access to
the three ordinary street names identified during development. The
third street remains uncovered. All 108 supplied operator cases,
779 operator cases per profile and 352 generated privacy cases per
profile passed. Differential testing found zero regressions in 24,576
cases. All 11,008 callback isolation checks passed.

The suite passed 1,164 tests without spaCy and 1,170 with it, including
87 properties. All 17 optional model tests and three smoke runs passed.
The security suite passed with seeds 101, 202 and 303. The release,
generalization and governance tools passed 29 tests.

Two runs under load hit test timeouts. A preparation test passed on
retry with seed 495442. The NVIDIA parity test timed out and the native
process crashed on exit. All 14 GLiNER tests passed in isolation with
the same seed (249049) and default timeout. The cause of the native
crash remains unconfirmed.

## Latency

We alternated main and candidate in four pairs per profile on an Apple
M4 Max with six BEAM schedulers, one caller and no competing model
jobs. Each run used 32 warm-up documents and a 192-document workload.
Fast processed 7,680 requests per run, Efficient 960 and each hybrid
192. Values are medians across runs.

| Profile | p50 (µs) | p95 (µs) | p95 change | Requests/s |
| --- | ---: | ---: | ---: | ---: |
| Fast | 115 → 114.5 | 542 → 548.5 | +1.20% | 5,169.31 → 5,153.40 |
| Efficient | 408 → 404 | 2,022 → 1,958 | −3.17% | 1,519.99 → 1,537.14 |
| Balanced | 21,255 → 21,016.5 | 28,291.5 → 30,768.5 | +8.76% | 45.53 → 44.22 |
| Accurate | 41,556 → 42,372.5 | 59,839 → 58,910.5 | −1.55% | 24.87 → 24.98 |

No profile crossed the 10% review threshold in this comparison.
Balanced had a higher p95 in two of four pairs. Accurate had a
higher p95 in one pair.

We repeated Balanced with the starting revision reversed in each pair.
Median p95 rose 2.15% (39,620 → 40,473.5 µs), with the candidate
slower in one of four pairs. The baseline varied substantially between
runs. These local measurements leave the size and cause of any
slowdown uncertain.

## Release assessment

**Keep v0.3.0 in review.** PR #57 addressed the IPv4 case. Three of
the four hybrid cases regained the previously protected location bytes.
A recipient can still read a hospital name in a medical context. That
could reveal a sensitive affiliation when linked to a person. The
synthetic case does not establish the recipient or whether such a link
is possible in the intended deployment.

The next decision belongs to the maintainers. Assess that exposure in
supported workflows. If material, protect it through an independently
justified organization or redaction rule and verify operator isolation.
If judged nonmaterial, document the scope, reasoning and acceptance.
Also review the precision cost of partial addresses and keep tracking
the earlier outside-label growth. No acceptance is implied here.

We used the original cases for diagnosis. This replay is regression
evidence. It leaves the [frozen audit](../generalization/README.md)
and [historical review](../release_governance/README.md) intact.
A release decision needs fresh independent evidence for the candidate.

## Reproduction

1. Use the [offline setup](../generalization/REPRODUCE.md) with separate
   checkouts of `93feff9` and `4a1e2d0`. Rebuild the PR #55 sample and
   check its SHA-256 against the [manifest](../generalization/manifest.json).
   Keep input text and per-document observations private.
2. In each checkout, call [ReleaseSample.run/2](../release_candidate/sample.exs)
   with the input and output paths and that digest. Check each revision,
   profile and row count. Compare ordered predictions and replacement
   ranges per document. Use `load_sample`, `split` and `assess` from
   [audit.py](../generalization/audit.py) for each profile. Its original
   CLI pins different revisions.
3. To locate the four cases on main, compare default redaction with
   `context_match: :substring`. Look for a substring location prediction
   that covers 13 or 21 previously exposed annotated location bytes
   on Gretel, or 27 location or 28 organization bytes on Urchade.
   Repeat both modes with a custom location operator. Compare the
   source ranges and lengths without logging source values.
4. Run [both development benchmarks](README.md#reproduce) and the
   [privacy controls](../generalization/REPRODUCE.md#run). For
   [latency](../redaction_coverage/performance.exs), use one caller and
   alternate the starting revision for four pairs per profile.

### Authored examples

For each row, cross the four left-hand variants with the four target
names. Check exact location detection and complete byte replacement of
the target through the public APIs. Only synthetic names appear below.

| Template | Variants | Target names |
| --- | --- | --- |
| Send to NUMBER TARGET, CITY. | 2/82 Denver, 31/6 Portland, 4/235 Santa Fe, 19/3 Madrid | Laurel Lane, Cedar Terrace, Birch Crescent, Holly Drive |
| Mail to UNIT, STREET, TARGET. | Apt. 16 / Briar Lane, Unit 10B / King Road, Suite 45 / Hillside Way, Floor 3 / Elm Grove | North Bay, Lake View, Monterey, West Haven |
| PREFIX TARGET, then call. | At the, Walk to, I left from the, Wait near | Lakeside Bus Station, Grand Central Rail Terminal, Olive Tram Stop, Harbor Ferry Terminal |
| PREFIX TARGET. | We work for, The invoice was paid by, Funding came from, The policy names | Hospital Santa Clara, Northgate Medical Group, Linden Bank, Willow Transit Holdings |
