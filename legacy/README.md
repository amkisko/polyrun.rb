# Polyrun Legacy

`polyrun-legacy` provides local and CI test sharding, suite preparation, and test reports on MRI Ruby 1.8.7 and newer on POSIX. Support is experimental. The smoke check also runs on JRuby and TruffleRuby Native. See [RFC 0011](../rfcs/0011-polyrun-legacy.md) for the contract.

## Install

Install the gem from RubyGems once released, or [build it from this checkout](#build-and-publish).

```sh
gem install polyrun-legacy
```

Both Polyrun gems install the `polyrun` executable. Give each gem a separate gem path. In Ruby code, load the legacy gem with `require "polyrun/legacy"`.

Planning and report commands use the Ruby installation's JSON library when available. On a Ruby 1.8.7 installation without JSON, install the pure Ruby implementation.

```sh
gem install json_pure -v 1.8.6
```

If the old RubyGems client cannot reach RubyGems, download the packages with a current client and use `gem install --local FILE.gem` under the old Ruby.

## Run shards

```sh
polyrun run-shards --workers 2 -- rspec spec/alpha_spec.rb spec/beta_spec.rb
polyrun run-shards --workers 2 -- bundle exec rspec -- spec/alpha_spec.rb spec/beta_spec.rb
polyrun run-shards --workers 2 --paths-file spec/spec_paths.txt -- bundle exec rspec
polyrun parallel-minitest --workers 2
```

Place paths before the command delimiter, pass them via `--paths-file` or `--paths-glob`, or separate them from command arguments with a second `--`. A single executable can take paths directly. With an explicit empty path list after the second `--`, a generic command can select its own work using the shard environment.

The `parallel-rspec`, `parallel-minitest`, and `parallel-sus` commands discover paths for that suite and use an installed runner when applicable. Append `-- COMMAND ARG ...` to substitute a runner, such as an older RSpec executable. The wrappers merge available coverage after a successful run. Use `--merge-coverage` with `run-shards` to opt in and `--merge-failures` to collect failure fragments even if a worker fails.

Each child gets zero-based `POLYRUN_SHARD_INDEX` and the requested `POLYRUN_SHARD_TOTAL`. With multiple workers, `TEST_ENV_NUMBER` is the one-based shard number. The runner skips empty partitions when distributing paths and returns the first failing worker's status in shard order. `--worker-log-dir DIR` writes stdout and stderr together to one log per shard. `--worker-timeout SEC` stops workers on timeout and returns 124. Ruby 1.8.7 measures this timeout with the system clock.

## Plan and run a CI shard

```sh
polyrun build-paths --glob 'spec/**/*_spec.rb'
polyrun plan --paths-file spec/spec_paths.txt --shard 0 --total 2
polyrun plan --paths-file spec/spec_paths.txt --timing polyrun_timing.json --total 2
polyrun ci-shard-run --paths-file spec/spec_paths.txt --shard-processes 2 -- bundle exec rspec
polyrun env --shard 1 --total 2 --database 'store_test_%{shard}'
```

`plan` emits the selected paths as JSON. Strategies include sorted `round_robin`, `preserve_order_round_robin`, timing-aware `lazy_robin` and `cost_binpack`, and `hrw` rendezvous hashing. A timing file implies `cost_binpack` unless a strategy is given.

Timing lookups resolve symlinks in existing parent directories. The plan keeps the paths supplied to the command. Cost-based strategies estimate missing durations from the mean of measured weights. A timing file with no measured runs cannot supply estimates. Use `--strategy round_robin` to distribute paths without estimates.

`ci-shard-run`, `ci-shard-rspec`, and `ci-shard-sus` run the selected global shard. Set `POLYRUN_SHARD_INDEX` and `POLYRUN_SHARD_TOTAL` in the CI job or pass `--shard` and `--total`. With multiple local workers, `POLYRUN_SHARD_MATRIX_INDEX` and `POLYRUN_SHARD_MATRIX_TOTAL` identify the global shard.

## Configure and prepare

```sh
polyrun -c polyrun.yml --suite smoke config workers
polyrun validate
polyrun doctor
polyrun prepare --dry-run
polyrun hook run before_shard --shard 0 --total 2
polyrun start
```

The CLI checks `polyrun.yml` and `config/polyrun.yml`. Use `-c` or `POLYRUN_CONFIG` for another YAML or JSON file. Named suites overlay the base settings. The supported settings cover worker count and timeout, partition strategy and paths, coverage formats, preparation, and explicit shell hooks. YAML configuration accepts data mappings, sequences, and scalars. YAML aliases and custom tags are rejected.

`build-paths` uses `partition.paths_build.all_glob` and writes `partition.paths_file` when configured. `prepare` supports the `default`, `shell`, and `assets` recipes. `start` prepares once before running the selected suite. Set `POLYRUN_SKIP_PREPARE=1` to skip this step. `hook run` executes a configured shell phase explicitly. Shard commands pass `POLYRUN_HOOKS_DISABLE=1` to workers.

## Merge coverage

```sh
polyrun merge-coverage
polyrun merge-coverage -i 'reports/shard-*.json' -o reports/merged.json --format json,lcov,console
polyrun report-coverage -i reports/merged.json -o reports/formats
```

By default, the merge reads `coverage/polyrun-fragment-*.json`, writes `coverage/polyrun-merged.json`, and prints a line coverage summary. Repeat `-i` to combine files and quoted globs. Supported formats are JSON, LCOV, Cobertura, console, HTML, CSV, and Markdown.

Supply SimpleCov-shaped fragments with a top-level `coverage` object or a `coverage` object per suite. The merge adds line hits, preserves `null` for non-executable lines and retains `"ignored"` lines. For each file, use either branch maps or an array of branch records across all fragments. Mixing the two, changing a counter into a decision map, or supplying invalid counts or incomplete records stops the merge with exit 2 and preserves the previous report. Supply fragments from a coverage tool that runs on your Ruby version or try the fixtures in this checkout's `legacy/examples/`.

## Timing and test results

```sh
polyrun merge-timing -i 'reports/timing-*.json' -o polyrun_timing.json
polyrun report-timing -i polyrun_timing.json --top 15 --format csv
polyrun merge-failures -i 'reports/failure-*.jsonl' --format json
polyrun report-junit -i 'reports/rspec-*.json'
```

Timing input can contain elapsed seconds or aggregate statistics per path. Records with `runs: 0` contribute failures and timeouts only. A measured duration of zero still counts in the plan.

Failure merging accepts worker JSONL or RSpec JSON. JUnit accepts RSpec JSON or Polyrun testcase JSON and exports XML, CSV, or Markdown. Each RSpec input with errors outside examples contributes one suite error row with the reported count. Supplied example, failure, and pending counts must agree with the examples. Invalid reports and output paths referring to an input, including through symbolic or hard links, return exit 2 without replacing the input or previous report.

## Support limits

The main gem includes database provisioning, the file-backed queue, the Quick runner, the Ruby hook DSL and automatic hook lifecycle, and the graph, mutation, and quality tools. Coverage collection stays with a test tool that supports your Ruby interpreter. Legacy's Cobertura export reports line coverage. Legacy's HTML export is a static summary by file.

## Validate

From the checkout root, run the focused specs on the project's current Ruby and the smoke check.

```sh
bundle exec rspec --options /dev/null legacy/spec
make smoke-legacy
```

Smoke defaults to `rbenv which ruby` (the active rbenv version, including `.ruby-version`). Override with `POLYRUN_LEGACY_RUBY` for another MRI, JRuby, or TruffleRuby Native executable. The focused specs use the same variable for their CLI subprocesses and otherwise use the current Ruby. RSpec itself runs on the project's Ruby.

Both checks run without Rails. The focused specs use a fixture executable to check delegation to `bin/rails`. See the release matrix in [RFC 0011](../rfcs/0011-polyrun-legacy.md#compatibility-checks).

## Build and publish

From the checkout root, run the following in a current Ruby environment with RubyGems publishing access. The release smoke uses the active rbenv Ruby unless `POLYRUN_LEGACY_RUBY` is set. Release versions are set in `lib/polyrun/legacy/version.rb` relative to this directory.

```sh
make release-legacy
```

The release runs the focused Legacy specs, the Legacy smoke check, builds `polyrun-legacy`, pushes to RubyGems, and creates the `polyrun-legacy-<version>` git tag and GitHub release. Use `ruby usr/bin/release_legacy.rb --build-only` for a local artifact, or `--artifacts DIR` to finish a partial publish.
