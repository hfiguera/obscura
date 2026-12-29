# v0.3.0 release evaluation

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
