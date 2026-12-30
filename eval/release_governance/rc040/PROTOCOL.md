# 0.4.0-rc.1 comparison protocol

Compare tag `v0.3.0` (`8e7c8631410cd1401cf1af2da69f37b35a1b204f`)
with the candidate containing this protocol. Pin the candidate commit in
the release record. Keep the application code from `02638cc` and use
the same lockfile, dataset selections and scoring scripts in both trees.

- Run [the paired harness](../../person_names/run.exs) for Fast, Efficient,
  Balanced and Accurate on 648 generated holdouts, 1,500 Synth v2 documents,
  500 Nemotron documents and 320 separate name controls. The controls consist
  of 256 positives and 64 negatives. Compare the input hashes and all labels.
  Use the same offline spaCy CPU and Emily GPU assets with fallback disabled.
- Count exact entity and byte-range matches, precision, recall, F1, full
  redaction of annotated spans, newly covered and exposed annotated bytes
  and changes outside annotations. Review every lost exact match, newly
  exposed byte, new negative hit or decrease in F1. Block unexplained
  privacy losses. A gain elsewhere cannot offset a disclosure.
- Use [the timing harness](../../person_names/time.sh) with two pairs in
  opposite order, 192 stratified documents, one caller and six schedulers.
  Compare medians of process p50 and p95. Flag p95 increases above 10% for
  review and repeated increases above 15% per the [benchmark policy](../../../docs/benchmark-status.md#regression-policy).
- Require CI, API contracts, deterministic fixtures, operator isolation,
  privacy controls and clean installation of the exact Hex archive. Record
  unresolved compatibility or disclosure issues as blockers.
- Publish aggregates only. These previously studied datasets support a
  regression check. They cannot establish accuracy on new data or replace
  the promoted benchmarks.
