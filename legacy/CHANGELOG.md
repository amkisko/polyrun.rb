# CHANGELOG

## 0.2.0 (2026-12-20)

- Keep failure and timeout counts from timing fragments with zero runs. Exclude their durations from measured statistics and shard estimates.
- Match timing keys through symlinked directories and preserve the original paths in shard plans.
- Reject timing estimates when the supplied file contains no measured runs. Use `--strategy round_robin` to distribute paths without estimates.
- Include RSpec errors outside individual examples in JUnit XML, CSV, and Markdown reports.
- Reject inconsistent RSpec summaries, invalid test results, and JUnit output paths that refer to an input file. Preserve the previous report on invalid input.
- Reject incompatible branch coverage formats and invalid counts instead of silently dropping hits.

## 0.1.0 (2026-12-01)

- Plan and run local or CI shards with round-robin, timing-based, and rendezvous assignments.
- Run RSpec, Minitest, and Sus suites, with worker timeouts and per-shard logs.
- Load suite configuration, prepare the environment, and run explicit shell hooks.
- Merge SimpleCov coverage, timing data, and worker failures. Export coverage reports and JUnit results.
