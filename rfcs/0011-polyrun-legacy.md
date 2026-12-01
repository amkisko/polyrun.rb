# RFC 0011: Polyrun Legacy

- Type: Standards Track
- Status: Draft
- Created: 2026-12-01
- Author: Andrei Makarov
- Relates: RFC 0003, RFC 0004

## Summary

Package experimental test sharding, preparation, and reporting as `polyrun-legacy` for POSIX hosts running MRI Ruby 1.8.7 or newer. Include JRuby and TruffleRuby Native in smoke checks.

## Motivation

Projects on older MRI need to build test path lists, plan and run shards, and combine reports in CI. The main `polyrun` gem requires Ruby 3.4 or newer.

## Guide-level explanation

Install `polyrun-legacy` in its own gem path and use `require "polyrun/legacy"` from Ruby.

```sh
polyrun build-paths --glob 'spec/**/*_spec.rb'
polyrun plan --paths-file spec/spec_paths.txt --shard 0 --total 2
polyrun ci-shard-run --paths-file spec/spec_paths.txt -- bundle exec rspec
polyrun run-shards --workers 2 -- bundle exec rspec -- spec/alpha_spec.rb spec/beta_spec.rb
polyrun merge-coverage -i 'coverage/polyrun-fragment-*.json'
polyrun report-junit -i 'reports/rspec-*.json'
```

## Reference-level explanation

### Planning and execution

`run-shards` accepts a positive worker count, defaulting to one. Select paths through a path file, repeatable globs, or positional arguments. Use `--` to start the command vector. A second `--` delimits trailing paths. With a single delimiter and no explicit path source, the first token is the executable and later tokens are paths.

`build-paths` writes a newline-delimited path list. `plan` emits `shard_index`, `shard_total`, `strategy`, `seed`, and the selected `paths`, with `shard_seconds` when timing applies. Strategies include sorted and preserve-order round-robin, `lazy_robin` for round-robin with timing estimates, `cost_binpack` for descending-cost placement onto the least loaded shard, and `hrw` for SHA-256 rendezvous hashing. A supplied timing map defaults to `cost_binpack`. Missing timing weights in cost-based strategies use the mean weight. Ties in cost placement choose the lower shard index.

Skip empty shards during path distribution. Without a path source, run generic commands on every shard. Pass the worker count as `POLYRUN_SHARD_TOTAL`, the zero-based index as `POLYRUN_SHARD_INDEX`, and the one-based index as `TEST_ENV_NUMBER` when the total exceeds one. Set `POLYRUN_HOOKS_DISABLE=1` for each child. `env` prints shell-escaped exports for the selected shard.

The CI commands select the global shard, run one process with its shard identity by default, and use local identities plus `POLYRUN_SHARD_MATRIX_INDEX` and `POLYRUN_SHARD_MATRIX_TOTAL` when fanning out in a multi-job matrix. A global shard with zero paths succeeds without running a command.

Wait for all workers. Return zero if all succeed, otherwise return the first failing status in shard order. A signal maps to 128 plus its number. A wall timeout stops remaining worker groups and returns 124. Per-shard output routing writes stdout and stderr together to a named file. Invalid CLI arguments return 2.

### Configuration and preparation

Read `polyrun.yml` or `config/polyrun.yml` by default. Allow an explicit YAML or JSON file and named suite overlays. Restrict YAML to ordinary maps, sequences, and scalars. `config` reads a dotted setting, `validate` reports unsupported top-level keys, and `doctor` summarizes the effective configuration.

`prepare` runs the configured default, shell, or assets recipe. Its dry-run output reports the planned actions. `start` prepares once before running the selected suite unless `POLYRUN_SKIP_PREPARE=1`. Explicit `hook run` executes a named configured shell phase.

The `parallel-rspec`, `parallel-minitest`, and `parallel-sus` wrappers select suite paths and run the test command. On successful runs the wrappers merge available coverage fragments. Generic runs can request coverage and failure merging separately. Failure merging can run after a worker failure while preserving its exit code.

### Reports

`merge-coverage` accepts repeated `-i` paths or globs and defaults to `coverage/polyrun-fragment-*.json`. Count a matched file once per expanded path. Accept top-level and per-suite coverage tables. Add integer line hits, preserve `null` when no count is present, and preserve `"ignored"` if any fragment marks a line ignored. Merge countable branches in SimpleCov maps and normalized branch records when their representations match.

Write a top-level `coverage` object to the JSON report and print a line coverage summary by default. Support JSON, console text, LCOV, Cobertura, HTML, CSV, and Markdown. `report-coverage` writes selected formats from one coverage document and emits their paths. Invalid fragments or unmatched inputs return 2 and preserve the previous report.

`merge-timing` reads scalar and aggregate timing entries. Merge counts and calculate the mean weighted by run count. `report-timing` ranks paths by their latest available timing weight and renders text, CSV, or Markdown. `merge-failures` accepts JSONL and RSpec JSON. `report-junit` accepts RSpec examples or Polyrun testcase objects and produces XML, CSV, or Markdown.

### Compatibility checks

Before each legacy release, run `make smoke-legacy` with these MRI releases on one x86-64 Linux host. Use the latest available patch release in each listed series.

- Ruby 1.8.7 and 1.9.3 cover the minimum supported Ruby and the 1.9 transition to encoding-aware strings. [Ruby 1.9 release notes](https://docs.ruby-lang.org/en/3.1/NEWS-1_9_1.html)
- Ruby 2.0 introduced keyword arguments, and Ruby 2.7 warns on argument conversions that change in Ruby 3.0. Use both as Ruby 2 endpoints. [Ruby 2.0 release notes](https://docs.ruby-lang.org/en/2.0.0/NEWS.html) and [Ruby 2.7 and 3.0 argument changes](https://www.ruby-lang.org/en/news/2019/12/12/separation-of-positional-and-keyword-arguments-in-ruby-3-0/)
- Ruby 3.0 and 3.3 cover the separation of keyword and positional arguments and the last Ruby minor below the main gem's 3.4 floor. [Ruby 3.0 release notes](https://docs.ruby-lang.org/en/3.2/NEWS_3_0_0_md.html)

Also run `make smoke-legacy` with the JRuby and TruffleRuby Native versions in the [alternative-Rubies workflow](../.github/workflows/alternative-rubies.yml). Legacy uses `Process.spawn` when the interpreter provides it and falls back to `fork` on MRI 1.8.7.

Use macOS for targeted smoke runs when process management or filesystem behavior changes. The recurring matrix varies the Ruby interpreter. The focused specs use a fixture executable to verify that the CLI hands test paths to `bin/rails`. Rails is outside the runtime matrix.

## Drawbacks

Both gems expose a command named `polyrun`, so installations require separate gem paths. The old runtime relies on a manual smoke test. Hosts without JSON must supply a compatible implementation for planning and reports. Ruby 1.8.7 uses wall time for worker timeouts.

## Rationale and alternatives

A sibling gem lets the legacy CLI carry its own Ruby requirement and version. Lowering the main gem's requirement would also commit its integrations and dependencies to older runtimes. The sibling focuses on the portable planning, execution, and reporting contracts.

## Prior art

RFC 0003 defines shard indexing and RFC 0004 defines coverage formats for the main gem.
