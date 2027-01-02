# v0.3.0 release evaluation

**Hold v0.3.0.** Main improved strict recall, F1 and full-span coverage
in every profile. Three profiles missed at least one predeclared fresh
sample check. The two hybrids also exposed previously protected bytes.
These measurements compare the v0.2.0 tag and the exact main commit
after PR #50. No recognition behavior changed for this evaluation.

## Fresh results

The [aggregate results](holdout.json) include 2,680 mapped annotations for
strict detection and another 1,447 for coverage only. Arrows run from the
tag to main. Percentages are pooled over the whole sample.

| Profile | Precision | Recall | F1 | Fully replaced / 4,127 | Main partial | Main exposed |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fast | 84.59 → 83.16 | 51.42 → 55.11 | 63.96 → 66.29 | 1,414 → 1,518 | 135 | 2,474 |
| Efficient | 66.99 → 67.02 | 67.16 → 70.82 | 67.08 → 68.87 | 1,962 → 2,073 | 336 | 1,718 |
| Balanced | 68.34 → 72.97 | 42.61 → 70.41 | 52.49 → 71.67 | 1,236 → 1,996 | 316 | 1,815 |
| Accurate | 68.34 → 72.97 | 42.61 → 70.41 | 52.49 → 71.67 | 1,236 → 1,996 | 316 | 1,815 |

| Profile | Newly protected bytes | Newly exposed bytes | Replaced outside labels | Growth as share of input |
| --- | ---: | ---: | ---: | ---: |
| Fast | 1,706 | 0 | 2,469 → 2,832 | +0.162 pp |
| Efficient | 1,743 | 0 | 3,777 → 4,123 | +0.154 pp |
| Balanced | 8,890 | 12 | 1,536 → 3,813 | +1.015 pp |
| Accurate | 8,890 | 12 | 1,536 → 3,813 | +1.015 pp |

The denominators are 57,347 unique annotated bytes and 224,387 input bytes.
Efficient alone passed all fresh checks. It still left gaps in 930 documents,
including annotations outside the mapping. This synthetic regression test
cannot establish production safety or a statistically reliable ranking.

### Follow-up priorities

1. Recover the **same location loss** on both hybrids. One 29-byte location
   went from 12 protected bytes to zero. On both profiles a diagnostic
   replay on main with the old entity request still missed it. Changing
   only `context_match` to `:substring` reproduced the old 12-byte NER
   match before conflict resolution. This implicates the old substring
   fallback removed in [PR #32](https://github.com/hfiguera/obscura/pull/32).
   Keep whole-word isolation. Test a targeted location policy on separate
   development examples with negative controls.
2. Review date/time boundaries and context. Fast gained 63 exact date/time
   matches on 128 additional predictions. Non-exact predictions overlapping
   gold rose by 37 and those without any overlap rose by 28. This explains
   the pooled precision loss despite 36 extra exact phone matches on just
   20 additional phone predictions. Unlabeled dates may count as errors.
3. Check excess replacement on both hybrids. Each gained 760 fully
   protected annotations, 706 of them dates or times. Each also replaced
   2,277 more bytes outside labels, **34 bytes over** the one-point budget.
   On main, 1,592 outside bytes fall under date/time predictions and 545
   under street predictions. These intersections describe prediction ranges,
   not attribution to a specific rule. Audit annotation completeness before
   tightening coverage. Freeze a different sample for the next blind check.

## Development controls

All profiles passed both controls across 2,648 documents. Full coverage
counts every one of 8,933 annotations. The separate precision request uses
the original eight labels including URL, whereas the fresh mapping includes
date/time in place of URL. These synthetic sets informed earlier changes.

| Profile | Fixed-label strict precision | Fully replaced | Uncovered annotated bytes |
| --- | ---: | ---: | ---: |
| Fast | 82.34% → 88.48% | 3,141 → 3,727 | 72,468 → 64,376 |
| Efficient | 64.28% → 67.76% | 4,980 → 5,569 | 52,584 → 45,255 |
| Balanced | 74.88% → 78.66% | 3,845 → 5,804 | 65,690 → 40,937 |
| Accurate | 74.87% → 78.47% | 3,888 → 5,823 | 65,308 → 40,724 |

The [benchmark aggregates](benchmarks.json) include the default detection
error breakdown. The supported denominator rose from 6,756 for Fast and
Efficient and 5,025 for the hybrids to 7,378 on main. Fast and Efficient
added organization to the default request. The hybrids added dates,
street addresses and titles. Compare like-for-like precision in the table
above. The authoritative Presidio matrix has a separate promotion protocol.

Use public `Obscura.redact/2` for all coverage comparisons. The detection
diagnostic passes pre-conflict candidates to anonymization. This agrees
with main but overstates v0.2.0 Efficient coverage on Nemotron by seven
full spans and 83 bytes. The tagged redactor resolves conflicts first.
Replaying all 500 Nemotron documents on the tag gave different source
ranges in eight documents with raw candidates and zero differences after
`Obscura.Conflict.resolve(candidates, :default)`. The report keeps those
diagnostic totals separate.

## Validation on main

* Clean `mix ci.base` passed including Hex audit, static checks, manifest
  verification and 1,146 ExUnit checks with spaCy. Without spaCy,
  `mix test --warnings-as-errors` passed 1,140. The additional 17 model
  tests passed in separate NER, privacy filter and GLiNER runs. All three
  real-model smoke evaluations passed. Six Python scorer tests passed.
* A concurrent Emily-enabled run timed out in the cache-progress test
  (40 ms inactivity window). The complete same-seed rerun (902861)
  without competing benchmarks passed 1,146 checks. ExDoc still warns
  about the hidden `Obscura.Internal.CoverageSpan.t()` reference.
* Zero regressions in 24,576 differential cases. All 11,008 callback
  isolation cases, 3,224 operator cases and 1,408 generated holdout cases
  (seed 80391) passed. The [previous holdout](../independent_privacy/README.md)
  had zero newly exposed annotated bytes against either of its historical
  references across 512 documents. All 256 probes passed.
* Security tests passed all 19 checks at each seed (101, 202, 303).
  The Hex archive built with security notices and without evaluation
  inputs, fixtures or the native executable. Version metadata, release
  tests and the changelog still need the release cut. No publication or
  new Linux measurements were performed.

## Performance

Medians over four alternating pairs on one Apple M4 Max, 128 GiB,
macOS 27.2.1, six BEAM schedulers. Each process warmed up with 32 inputs,
then measured 7,680 Fast, 960 Efficient or 192 hybrid calls to the default
redactor. Fast used BEAM, Efficient used one Accelerate CPU worker and
both hybrids used Emily on GPU. Timing was isolated from the test runs.

| Profile | p50 ms | p95 ms | p95 change | Requests/s | Peak process RSS MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 0.108 → 0.116 | 0.506 → 0.530 | +4.74% | 5,478 → 5,243 | 130 → 135 |
| Efficient | 0.422 → 0.404 | 1.953 → 1.982 | +1.49% | 1,489 → 1,535 | 119 → 127 |
| Balanced | 22.593 → 20.599 | 26.146 → 24.749 | −5.34% | 43.4 → 48.0 | 1,580 → 1,554 |
| Accurate | 50.385 → 43.573 | 63.471 → 62.511 | −1.51% | 22.4 → 24.3 | 2,973 → 2,984 |

No median p95 exceeded the review threshold. Accurate p95 ranged from
53.47 to 109.93 ms on the tag and 51.94 to 68.58 ms on main. The small
median change is inconclusive. All runs are included. The separate
Efficient worker peaked at 90.1 → 89.3 MiB. The JSON records GPU peaks
separately because memory is shared on this host.

## Decision rules frozen before scoring

Compare v0.2.0 (`95c0290`) with PR #50 main (`7af1853`) under their own
locks, the same Elixir/OTP and cached models. Evaluate Fast, Efficient,
Balanced and Accurate separately, offline, with no model fallback. A missing
run or failed check blocks a recommendation to ship.

* Require the suite and existing privacy checks to pass on main. On the
  [development corpora](../redaction_coverage/README.md) require no decline
  per profile in pooled full coverage or strict eight-label precision.
  Report default detection errors separately.
* On the fresh sample require zero newly exposed annotated bytes in **each
  document**, including unsupported annotations. Gains elsewhere cannot
  cancel a loss. Require nondecreasing pooled strict precision and recall
  on the mapped labels and at most one percentage point growth in the
  share of input bytes replaced outside annotations, per profile.
* Flag median warm p95 latency regressions over 10% for review before
  release. Use four single-caller pairs per profile, alternating order,
  on the same 192-document performance workload. Report p50, throughput
  and memory alongside p95. These are local measurements, not service SLOs.

## Fresh sample

Use [Gretel English synthetic PII](https://huggingface.co/datasets/gretelai/gretel-pii-masking-en-v1/tree/e06eb1499ca8d54470f085021cd8e54f9efac7fd)
(Apache-2.0), specifically the publisher's train partition. Obscura's
[earlier evaluation](../efficient/prepare_accuracy.py) used validation and
test. Independence here means new documents held out from Obscura development.
The source family is shared and model pretraining overlap is unknown.
Keep the original text including punctuation. Do not tune on this sample.
Use a new sample for any subsequent blind decision.

Order by SHA-256 of original UTF-8 text then UID. Select the first 1,024
unique documents with alignable annotations. Six candidates had unaligned
values. Check for normalized text overlap (NFKC, case folding and whitespace
collapse) with 13,344 prior inputs across the three development corpora,
Gretel validation and test, Redact English and independent privacy. Fail
on any overlap. The frozen JSON has 224,387 text bytes and 4,127 spans.
Its SHA-256 is `582bc2a9e2d88fedf688213a9e2677e94f44cf3b1e60b0e686c6259087d61a98`.

Use the [existing Gretel mapping](../efficient/prepare_accuracy.py) and all
literal occurrences bounded by Unicode non-word characters or text edges.
Merge whitespace-separated person components. Deduplicate identical
label and byte ranges. Pool unmapped types as other for coverage only.
Score exact label and half-open UTF-8 offsets one-to-one on mapped labels
from default analysis. For coverage use the union of default replacement
ranges irrespective of predicted type. Missing annotations can penalize
valid detections. Keep text, row identifiers and per-document results local.

## Reproduce

Use Python 3.11 with PyArrow (tested with 25.0.0) for preparation and
the scorer tests. The comparison uses Python 3.10+ standard library only.
Start at the repository root with the [benchmark inputs](../redaction_coverage/README.md#reproduce)
and [earlier Gretel files](../efficient/prepare_accuracy.py) cached. Prepare
`selection.json` as in [independent privacy](../independent_privacy/README.md#reproduce)
and set `prior` to its absolute path. The sample and both raw run files
must stay private.

```sh
set -e
umask 077
work=$(mktemp -d)
export MIX_ENV=test
base=https://huggingface.co/datasets/gretelai/gretel-pii-masking-en-v1
rev=e06eb1499ca8d54470f085021cd8e54f9efac7fd
curl -fsSL "$base/resolve/$rev/data/train-00000-of-00001.parquet" -o "$work/train.parquet"
mix run -e '
  alias Obscura.Eval.Operational.Dataset
  rows = for name <- Dataset.names(), {:ok, data} <- [Dataset.load(name)], row <- data.samples, do: row.text
  File.write!(hd(System.argv()), Jason.encode!(rows))
' "$work/dev.json"
python3 -B eval/release_candidate/test_score.py
python3 -B eval/release_candidate/prepare.py "$work/train.parquet" "$work/dev.json" "$prior" "$work/sample.json"
```

Prepare separate checkouts at the two frozen commits. Use Elixir 1.20.5
and OTP 29.2.1 in both, overriding the older tag's tool versions. Install
each locked dependency graph with `MIX_ENV=test`, `OBSCURA_REAL_MODEL_BACKEND=emily`
and `mix deps.get --only test --check-locked`. Set `OBSCURA_COMPATIBILITY_RUNTIME=1`
on the tag to omit optional development tooling. Make the same verified
datasets, spaCy executable, model directory and GPU model caches available
to both. Run with no other benchmarks competing for resources.

```sh
OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise bash eval/release_candidate/compare.sh /path/to/tag /path/to/main "$work/sample.json" "$work/results"
```

The script loads main's evaluation helpers into the tag VM for the two
development benchmarks only. The metrics helper extracts the unchanged
matching logic into a public function. The tag has no detection error
or redaction coverage module. Both the holdout and performance runs
use the original public APIs without loading those helpers. The holdout
scorer writes aggregate results and exits 1 on a missed criterion. Review
the separate development checks, latency flags and privacy tests before
making a release decision. No report here replaces the
[authoritative comparison](../../docs/benchmark-status.md).
