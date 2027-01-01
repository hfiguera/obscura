# Obscura 0.5.4 validation protocol

Compare v0.5.3 (`f48c731`) with the candidate based on `eed3f5c`.
Pin the package snapshot, lockfile and exact archive installed by both
consumers. Retain only aggregate evidence in Git.

- Replay the 0.5.2 selections on both builds with all default entities,
  the deterministic phone parser and the same offline assets. Check Fast,
  Efficient, Balanced and Accurate on 648 Generated Large, 1,500 Synth v2,
  500 Nemotron and 5,000 Gretel records plus 320 controls. Require identical
  typed byte spans and replacement ranges, including omitted-profile parity
  with Fast. Block any drift. These checks do not measure unseen accuracy.
- For explicitly configured rules, verify one-call account redaction,
  extensions of supported types, invalid rules, entity scoping, model
  retention and disabled built-ins. Exercise the real models. Verify the
  original migration controls. Require capture by name and number, label
  scoping, unchanged adjacent values and exact restoration on all profiles.
- Require passing base, compatibility and optional checks, stable API,
  deterministic fixtures, privacy holdouts, operator isolation, unchanged
  reader traces and postal controls. Require clean installs of the same
  archive on minimum and current Elixir and check the unpacked package.
- Use the 0.5.2 standard latency panel on six schedulers with two opposite
  orders. Repeat profiles with over 10% median p95 growth. Review flagged
  profiles and any repeated increase over 15%. This patch makes no new
  performance claim or change to postal scanning or batch input ownership.
