# Obscura 0.5.0 release protocol

Compare the 0.4.0 tag (`df783413c7bc8d4896ee73da5aacca0b39a7bcab`) with
the 0.5.0 package prepared from `224fdf2`. Pin the candidate, lockfile,
runtime trees and archive checksum in the release evidence. Use identical
offline assets, six schedulers, spaCy CPU and Emily GPU with fallback disabled.

- Use the [paired harness](../../person_names/run.exs) and the same inputs as
  [0.4.0](../rc040/PROTOCOL.md). Compare Fast, Efficient, Balanced and
  Accurate on 648 generated holdouts, 1,500 Synth v2 documents, 500 Nemotron
  documents and the 320 name controls. Check omitted-profile behavior too.
  Require equal input hashes, labels, predicted spans and replacement ranges.
  Review any differences before shipping. A newly exposed annotated byte or
  unexplained privacy regression blocks release.
- Run two warm [timing pairs](../../person_names/time.sh) per profile in
  opposite orders on 192 stratified documents with one caller. Compare
  medians of p50 and p95. Review p95 increases over 10% and repeat flagged
  profiles in both orders. Apply the [regression policy](../../../docs/benchmark-status.md#regression-policy).
- Require base and compatibility CI, stable API and option contracts,
  deterministic fixtures, callback isolation, operator and privacy checks,
  and clean Hex consumers on the minimum and current Elixir versions.
  Review strict validation and repository-only command migration explicitly.
- Keep raw results private. Report aggregates only. These development
  datasets test regressions and cannot establish accuracy on unseen data.
