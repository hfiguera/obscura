# Obscura 0.5.2 validation protocol

Compare tag `v0.5.1` (`15c957f100e2fecc301a6ce831875f6531f82e24`)
with the release candidate based on `84e9dc1`. Pin the comparison and package
commits, source objects, lockfile, selection hashes and archive digest. Use the
same inputs, hardware and offline assets for both versions. Keep raw results
private. These are regression checks on previously studied data.

- Exercise all default entities in Fast, Efficient, Balanced and Accurate,
  with deterministic phone detection. Verify omitted-profile parity with
  Fast. Use native spaCy CPU and Emily GPU with fallback disabled.
- Keep the previous three selections (648 Generated Large, 1,500 Synth v2,
  500 Nemotron) and 320 name controls. Include the complete 5,000-document
  Gretel held-out split. Compare all labels, exact typed UTF-8 byte spans,
  replacement ranges, fully covered labels, protected bytes and changes
  outside annotations. Report each dataset and the four-dataset total.
- Check any lost exact hit, newly exposed annotated byte, new negative
  control hit or decrease in F1. Block unexplained losses of privacy or
  operator isolation. Account for tradeoffs outside annotated spans.
  Improvements elsewhere cannot offset a disclosure.
- Record observed per-document analysis plus anonymization durations in
  the full replay. For the release latency check use the established
  192-document single-caller redaction workload, six schedulers and two
  opposite-order pairs. Repeat flagged profiles above 10% median p95
  growth. Review repeated increases over 15% under the benchmark policy.
- Require base and compatibility CI, optional suites, stable API tests,
  fixtures, operator isolation, privacy holdouts and real spaCy checks.
  Verify the unpacked package on minimum Elixir and install the exact
  archive in clean minimum and current consumers. Require a successful
  gate against the tested checksum before publication.

- Expect reviewed postal changes only in Fast, its default alias and
  Efficient. Block unreviewed changes, lost exact hits, newly visible label
  bytes, unauthorized callbacks or new negative control hits. Report
  precision, F1 and collateral replacement costs separately.
- Measure all 14 entities on all four datasets for Fast and Efficient with
  fresh and reused workers. Use six paired redaction rounds and four paired
  native batch analysis rounds with alternating version order. Pass identical
  JSON slices to both versions. Exclude model startup. Verify complete output
  hashes separately. Report median round means, tail latency and pooled
  per-document costs. Keep this diagnostic separate from the release gate's
  standard latency panel.
