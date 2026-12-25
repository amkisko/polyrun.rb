# CHANGELOG

## 3.4.0 (2026-12-25)

- Enable experimental benchmark comparisons with `quality.history.enabled` or `--enable`.
- Save verified workload measurements with `polyrun pressure record`. Compare them against an explicit baseline with `pressure compare` without moving the baseline.
- Set absolute limits, relative allowances or both for elapsed time, CPU time, memory, allocations, reads and throughput.
- Compare two trusted Git commits with `pressure diff`. Alternate the run order and repeat suspected regressions before reporting a failure. Uncommitted changes are excluded.
- Check for `INCOMPLETE` when measurements are missing or the comparison is inconclusive. Use `--profile PATH` with StackProf to investigate a confirmed regression.
- Reject coverage benchmark results for the wrong workload or a different merged output. Require every sample of a budgeted metric to be available.
- Print `false` from `polyrun config` when a configuration path resolves to false. A missing path still exits 1.

## 3.3.2 (2026-12-21)

- Keep a method defined when `mutate` replaces its body and the method uses a method-level `rescue` or `ensure`.

## 3.3.1 (2026-12-21)

- Prevent missing or repeated examples when CI jobs use different checkout directories. In example mode, `hrw`, `rendezvous` and `weighted_hrw` now assign project files by relative path and line number. The same fix applies to entries missing from a saved `stable_cost_binpack` plan.
- Regenerate all matrix plans with the same Polyrun version when upgrading. Existing example assignments can change. Each job still receives its local absolute paths.
- Use the new `docs/CHECKING_PARALLEL_RUNS.md` guide and `examples/partition_strategies/check_manifests.rb` to check for missing, repeated or misplaced examples in unconstrained HRW plans.

## 3.3.0 (2026-12-19)

- Add experimental `polyrun property run` checks for explicit examples and seeded inputs in trusted Ruby files.
- Replay a case by seed and index without storing inputs. Use `property replay --report` to verify a failure against declared revisions and public fixtures.
- Save original and reduced failing inputs privately when enabled. Replay them after a fix with `--case` and `--mode regression`.
- Keep private `.polyrun-case.json` files out of staged project copies.
- Use `--shrink` to look for smaller inputs that fail the same assertion. Keep the original seed and index for replay.
- Check command sequences against a model and verify that rejected commands leave the observed state unchanged.
- Test recovery from scheduled exceptions on disposable fixtures with a separate fault injection setting.
- Select the active `module_function` export or later singleton definition in `mutate --observed`. Reject ambiguous matches and treat operator names literally.
- Require direct RSpec mutation checks to run the same nonempty set of examples. Exclude setup and teardown errors from detected mutations.
- Finish outstanding operations and stop all writers before upgrading a shared file queue. Keep the entire queue directory together, including `done.jsonl`.
- Recover interrupted claims, acknowledgements and reclaims without counting any occurrence of a repeated path twice.
- Preserve recorded retry decisions across changes to the retry limit.
- Stop recovery on conflicting records or incompatible acknowledgements and reclaims interrupted before the upgrade.
- Wait the full configured interval before reclaiming stale leases and skip leases locked by running commands.
- Reject acknowledgements and heartbeats for replaced leases.
- Keep queues separate when directory names contain pattern characters.
- Reduce repeated reads of retry counters and completed paths across workers on filesystems with distinct change timestamps.
- Reduce memory allocations when acknowledging individual paths and reclaiming unfinished work.
- Fail `run-queue` when a batch fails even if every isolated rerun passes. Count primary commands across workers, including the last partial batch.
- Apply current pin and serial rules to saved assignments. Honor relative pins for example locations under symlinked project roots.
- Reject missing, unreadable or malformed constraint files.
- Preserve shard ordering with very small positive `weighted_hrw` weights.
- Reduce repeated work when planning large suites and sort equal-weight files by path in partition reports.
- Keep event counts from zero-run timing fragments and distinguish missing timings from measured zero durations.
- Merge branch counts across workers for each decision and outcome, including separate decisions on the same line.
- Include RSpec errors outside individual examples in JUnit XML, CSV and Markdown reports.
- Reject empty input sets, inconsistent results, unmatched patterns and output paths that overwrite an input in `report-junit`.
- Preserve the previous report if conversion fails.

## 3.2.2 (2026-12-09)

- Pass database URLs from `polyrun.yml` to single-process `ci-shard-run`, `ci-shard-rspec`, and `ci-shard-sus` jobs when hooks are absent or disabled.
- Keep matrix shard identifiers consistent between path selection, hooks, and worker coverage fragments.
- Report single-process test runs terminated by a signal as failures to CI and teardown hooks.
- Prefer Command Line Tools for `make native-extension` on macOS when that toolchain is installed, so release builds avoid Xcode linkers that reject newer MacOSX SDK stubs.

## 3.2.1 (2026-12-03)

- Finish installation and use the Ruby coverage merger when native coverage acceleration cannot be built.
- Reduce the time and memory allocations needed to merge coverage with the Ruby implementation.

## 3.2.0 (2026-12-01)

- Add the experimental `polyrun-legacy` gem for local and CI sharding, suite configuration, preparation, and test reports on MRI Ruby 1.8.7 and newer on POSIX. The Legacy smoke check also runs on JRuby and TruffleRuby Native.
- Give the mutation baseline at least five seconds and use the configured timeout for each mutation.
- Build an extension-free `java` gem for JRuby and exercise installed sharding and artifact reporting on JRuby and TruffleRuby Native (RFC 0012).
- Handle `SIGINT` and `SIGTERM` while waiting for shard workers on JRuby and TruffleRuby so worker groups stop before Polyrun exits.
- Accept TruffleRuby's line coverage format for per-example deltas and report unavailable branch coverage before starting collection.
- Add a maintainer smoke run for a Spinel-compiled shard worker using the Polyrun legacy partition library.

## 3.1.0 (2026-11-14)

- Run graph indexing, curated mutation, observe, and measure against this repository (`make quality-self`, quality CI).
- Stage the project-root `coverage` report tree by path so nested library directories named `coverage` still copy into mutation and graph sandboxes.
- Expand absolute `--root` only when the flag is present so a relative project path is not resolved against itself.
- Tighten mutation and staging contracts used by the self gate; drop a redundant `master.key` basename check covered by `.key` suffix exclusion.
- Add experimental opt-in `graph index`, `inspect`, `plan`, `check`, and `apply` commands for guarded Ruby source edits, with staged test commands and recovery after interrupted writes.
- Add Polyrun's experimental mutation engine with selectable operators, a clean baseline, isolated test runs, bounded workers, deterministic shards, and explicit undetected or incomplete results.
- Add opt-in `observe` for bounded Ruby call reports and `measure` for command resource reports and ceilings.
- Add shared root-level defaults and validated feature and suite settings for activation, commands, source filters, resource budgets, reports, and per-example quality. Inspect effective settings with `polyrun config`.
- Resolve configured per-example quality activation from the integration's project root.

## 3.0.1 (2026-11-12)

- Stop writing `simplecov_version` from `Polyrun::VERSION` into coverage JSON meta. Keep the key only when a fragment already carried a real SimpleCov value; use `polyrun_version` for Polyrun.

## 3.0.0 (2026-11-12)

- Rename `Polyrun::RSpec` to `Polyrun::RSpecSupport` and `Polyrun::Minitest` to `Polyrun::MinitestSupport` (requires `polyrun/rspec_support` / `polyrun/minitest_support`). Hard cut: old constants and require paths are removed (RFC-0007).
- Fix `Polyrun::Reporting::RspecJunit.install!` raising `NoMethodError` on `configure` when RSpec wiring was already required (`::RSpec` qualification).
- Add Sus as a first-class suite: `partition.suite: sus`, `test/**/*.rb` globs, auto-detect via `config/sus.rb`, `parallel-sus`, `ci-shard-sus`, and `Polyrun::SusSupport` (RFC-0008).
- Treat Covered-style `COVERAGE` (non-falsey) as coverage-wanted for `Coverage::Collector` / SusSupport `install_coverage!` (RFC-0008).
- Classify Sus-style `test/**/*.rb` paths as `:sus` instead of `:quick` during suite inference.
- Extend `Polyrun::Quick`: `config/polyrun_quick.rb` suite hooks and `add_load_path`, `around`, error-aware `after`, `with` / `subject`, `be` / `be_a` / `raise_exception`, slowest-example summary (RFC-0009).

## 2.2.9 (2026-11-07)

- Add `Polyrun::Benchmark::Pressure` for load benches: wall/CPU/RSS/heap/GC plus optional storage and network byte deltas, with target ceilings for iterative pressure runs.
- Add `benchmarks/load.rb`, `benchmarks/cooker.rb`, and Make targets (`bench-load`, `bench-calibrate`, cooker propose/gate) for coverage-merge pressure matrices; JSON under `benchmarks/output/`.
- Speed coverage merge on the hot path: faster fragment read/parse, cheaper empty-meta merges, and native merge micro-optimizations (hash capacity, Fixnum line hits, empty-operand early return).

## 2.2.8 (2026-11-04)

- Honor top-level `workers:` in `polyrun.yml` when `POLYRUN_WORKERS` is unset (`polyrun config workers`, `start`, `run-shards`, `run-queue`, `doctor`).
- Resolve coverage from `config/polyrun_coverage.yml` when that file is present, and otherwise from inline `coverage:` in `polyrun.yml`. Map `formats` and a directory `output_path` to the report keys.
- Apply the selected suite and an explicit `-c` or `POLYRUN_CONFIG` to coverage collection, the merge gate, and `polyrun doctor`.
- Add `polyrun validate` for unknown top-level keys and a non-mapping YAML root.
- Add `version`, `start`, empty `hooks`, and `merge_failures` commentary to the Rails `polyrun init` template.
- Add named `suites:` overlays selected with `--suite` or `POLYRUN_SUITE` (partition membership, workers, and related top-level keys).
- Add `polyrun doctor` for the effective config summary (file, suite, start gates, database adapter and shards, coverage source).
- Accept `POLYRUN_SKIP_PREPARE` and `POLYRUN_SKIP_DATABASES` as the skip switches. Keep `POLYRUN_START_SKIP_*` working, with a deprecation warning.
- Add `polyrun init --profile rails-prepare-task`, which writes `lib/tasks/polyrun_prepare.rake`.

## 2.2.7 (2026-11-04)

- Fix `Polyrun::Coverage::Collector` finish raising `uninitialized constant Polyrun::VERSION` when only `polyrun/coverage/rails` (or `polyrun/coverage/collector`) is required.

## 2.2.6 (2026-10-29)

- Fix `polyrun start` auto database provision when `databases:` uses a non-Postgres adapter (`mysql2`, trilogy, …): skip CloneShards with a clear warning (or exit 1 if `start.databases: true`); keep `template_db` / `shard_db_pattern` for URL shaping.
- Fail `db:clone-shards` / `db:setup-shard` before `psql` when the inferred adapter is not PostgreSQL.
- Pass `postgresql:` host, port, username, and password from `polyrun.yml` into `psql` during shard provision (password via child `PGPASSWORD`).
- Fix implicit path runs so tokens after `--` stay the worker command, and `--paths-file` is passed before `--`.
- Accept `polyrun start --workers=N` (equals form) so shard DB provision matches worker count.
- Reject `databases.shard_db_pattern` without `%{shard}` / `%<shard>d`, and refuse patterns that resolve to `template_db`.
- Redact database passwords in `db:*` / CloneShards dry-run shell logs.
- Raise when an explicit `-c` / `POLYRUN_CONFIG` path is missing; map `Polyrun::Error` to exit 2.
- Validate `run-queue --workers` (1..max) and exit forked queue workers with `exit!`.
- Fix SpecQuality `minimum_unique_lines_per_example` gate for thresholds above 1; keep only positive or CPU profile deltas.
- Align file-granularity timing cost keys with realpath normalization so cost binpack hits under symlink roots.
- TERM shard workers before draining routed worker output on SIGINT/SIGTERM; skip empty queue leases.
- Recover interrupted queue claim/ack/reclaim via `intent.json`; age leases by `heartbeat_at`; quarantine poison paths after `POLYRUN_QUEUE_MAX_ATTEMPTS` (default 3).
- On a failed `run-queue` batch, re-run paths one-by-one and ack successes so a poison path does not requeue neighbors.
- Spawn shard workers in their own process group and signal the group on timeout/interrupt; abort already-started workers if a later spawn fails.
- Cache coverage HTML ERB templates; fold merge fragments without retaining full JSON documents; share plan/run-shards timing cost resolution.
- Clarify `run-shards` interleaved-output notice: RSpec summary counts apply to individual shards (no false per-worker total).

## 2.2.5 (2026-09-24)

- Fix bare `polyrun` suite selection when both `spec/` and `test/` exist: honor `partition.suite`, else infer from `partition.paths_file`, else filesystem auto-detect (RSpec first).
- Exit 2 when `partition.suite` disagrees with `paths_file`, or when `run-shards` paths infer a different suite than a recognizable command after `--`.
- Add `parallel-minitest` and `parallel-quick` CLI subcommands (same shape as `parallel-rspec`); they do not run `start` prepare or database bootstrap.
- Recognize `bin/rails test` and compact `ruby -Itest` in the suite/command mismatch guard; strip `path:line` locators before classifying paths.
- Skip legacy `spec/spec_paths.txt` when `partition.suite` is `minitest` or `quick`; allow mixed path lists only with suite-agnostic custom runners.

## 2.2.4 (2026-09-04)

- Fix `DEBUG_SQL` / `POLYRUN_DEBUG_SQL` raising `NoMethodError` for `loggable_sql?` when the SQL subscriber runs on an RSpec example group.
- Add `rfcs/` starter pack: process (RFC 0001), positioning (RFC 0002), and Standards Track design RFCs 0003–0006 for shard layouts, coverage merge, hooks, and partition config.

## 2.2.3 (2026-08-16)

- Fix `merge-failures` `Encoding::CompatibilityError` when JSONL or RSpec JSON contains UTF-8 and the process locale is US-ASCII; read fragments as UTF-8
- Join worker output forwarders before closing pipe ends so shard logs keep the last bytes after a worker exits

## 2.2.2 (2026-07-25)

- BREAKING: Require Ruby 3.4 or newer
- Fix `Process.spawn` for string worker commands so the command is one argv element instead of character-splatted
- Drain remaining worker pipe output when the forwarder hits `IOError` or `Errno::EPIPE`

## 2.2.1 (2026-07-13)

- Fix per-example timeout leaving ActiveRecord connection pools in a bad state after `Timeout` interrupts database I/O; disconnect all pools on timeout (adapter-agnostic).
- Fix `DEBUG_PROSOPITE=1`, `DEBUG_SQL` / `POLYRUN_DEBUG_SQL`, and `DEBUG_TRACE` / `POLYRUN_DEBUG_TRACE` requiring `POLYRUN_EXAMPLE_DEBUG=1`; each flag is standalone again.

## 2.2.0 (2026-07-13)

- Fix `install_example_rails_logging!` raising `NameError` when example-debug Rails logging runs under `POLYRUN_EXAMPLE_DEBUG=1`.
- Improve spec-quality per-example coverage diff: sparse scoped snapshots, track-aware diff without a second full blob copy, and optional lazy profile dimensions.
- Add CSV and Markdown exports for coverage, timing, spec-quality, and failure merge reports.
- Add `report-junit --format xml|csv|markdown` (XML remains default for CI).
- Add `Polyrun::Benchmark::Profile` / `report-benchmark` / `polyrun bench`; benchmark runs write JSON sidecars under `tmp/benchmarks/` with optional `POLYRUN_BENCH_FORMATS`.
- Add optional native coverage merge acceleration (`ext/polyrun_coverage_merge`: `merge_line_arrays`, `merge_two`, `line_counts`) with Ruby fallbacks.
- Add RSpec performance benchmarks (`rake bench_performance`, `spec/performance/`) with profile logs under `tmp/benchmarks/`.
- Include `csv` and `markdown` in default post-merge coverage formats (`POLYRUN_MERGE_FORMATS`).

## 2.1.3 (2026-07-10)

- Add `Polyrun::WorkerOutput` for per-shard worker stdout/stderr routing (`POLYRUN_WORKER_OUTPUT_ROUTING=1` or `POLYRUN_WORKER_LOG_DIR`); optional prefixed TTY echo (`POLYRUN_WORKER_OUTPUT_PREFIX=0` for log-only).
- Add `partition.paths_build.exclude_prefixes` to omit path prefixes from `build-paths` / `start` while keeping files runnable outside polyrun.
- Add `Polyrun::RSpecSupport.install_example_debug!`, `install_example_timeout!`, `install_example_rails_logging!`, `install_example_prosopite!` (`POLYRUN_EXAMPLE_DEBUG=1` and related env vars).
- Add `Polyrun::RSpecSupport.install_sharded_formatter_compat!` for progress formatters (e.g. Fuubar) under `POLYRUN_SHARD_*`.

## 2.1.2 (2026-07-05)

- Fix per-example timing JSON when RSpec supplies `absolute_file_path` metadata; fix formatter registration when `install_example_timing!` uses a custom output path.

## 2.1.1 (2026-07-05)

- Fix HTML coverage report `Encoding::CompatibilityError` when source files contain UTF-8; read templates, assets, and source lines as UTF-8 in `formatters_html.rb`.

## 2.1.0 (2026-07-03)

- Add experimental per-example spec quality (`Polyrun::SpecQuality`): `POLYRUN_SPEC_QUALITY=1`, worker JSONL fragments, `merge-spec-quality`, `report-spec-quality`, and `run-shards --merge-spec-quality`.
- Add `Polyrun::RSpecSupport.install_spec_quality!`, `Polyrun::MinitestSupport.install_spec_quality!`, and Quick example hooks; `polyrun init --profile spec-quality`.
- Add `Polyrun::Coverage::ExampleDiff` for per-example line hit deltas from `Coverage.peek_result`; record per-example factory counts via `Data::FactoryCounts`.
- Report zero-hit examples, line churn, hot lines, shard attribution, optional partition hints (`report-spec-quality --plan`), optional CPU/GC/IO profiling (stdlib), and CI gate thresholds in `config/polyrun_spec_quality.yml`.
- Document spec quality in `docs/SPEC_QUALITY.md`.

## 2.0.0 (2026-07-03)

- Add `polyrun run-queue` to init a file-backed queue and run N workers that claim batches until drained; `--on-failure exit|requeue` reclaims open leases when a worker exits before ack.
- Add `polyrun queue reclaim` with `--older-than DURATION` (`10m`, `1h`, …) and optional `--worker ID`; add `Queue::FileStore#reclaim!` and `#reclaim_lease!`.
- Add partition imbalance and dominant-file reports after `plan` and `run-shards` (`Partition::Reports`); warn on stale or missing timing coverage before cost-based partition (`Partition::TimingDiagnostics`).
- Add partition strategies `lazy_robin` (sorted round-robin with timing diagnostics), `preserve_order_round_robin` (paths-file order), `stable_cost_binpack` (stable assignment with LPT fallback), and `weighted_hrw` (rendezvous with `shard_weights`).
- Add `partition.stable_assignment_file` and `partition.shard_weights` for stable binpack and weighted HRW; wire into `plan` and `run-shards`.
- Add `Polyrun::Timing::Stats` for rich timing entries (`last_seconds`, `mean`, `p95`, `runs`, `failures`, `timeouts`); `merge-timing` merges via `Stats.merge_entries` and emits `Timing::VarianceReport` warnings.
- Add `POLYRUN_HRW_FAST_SCORE` for faster deterministic HRW scoring.
- Auto-select `cost_binpack` when `partition.timing_file` or `--timing` is set and strategy is not explicit; load timing for `lazy_robin` and diagnostics even when strategy stays round-robin.
- Fix `paths_build` glob stages to match against the remaining pool (`File.fnmatch?`) instead of re-globbing the cwd.
- Warn when a database URL has no database segment (shard suffix skipped); name `shard_index` in `CloneShards` errors.
- Refactor LPT forced-item handling into a single pass before free-item balance.
- Add Makefile, Prayfile, and root `polyrun.yml`; run repo specs via polyrun in CI.
- BREAKING: `partition.timing_file` without an explicit `strategy` now implies `cost_binpack` instead of `round_robin`.
- BREAKING: `merge-timing` output entries are objects with timing stats, not bare scalar seconds; tools that read merged JSON must accept objects or use `Stats.binpack_weight`.
- BREAKING: `paths_build` glob stages filter the staged pool only; membership and order can differ from prior re-glob behavior.

## 1.5.0 (2026-05-04)

- Add `run-shards --worker-timeout SEC` and `POLYRUN_WORKER_TIMEOUT_SEC` (wall time per worker since spawn); stop stuck workers; record exit 124 for that shard.
- Add `run-shards --worker-idle-timeout SEC` and `POLYRUN_WORKER_IDLE_TIMEOUT_SEC`; parent reads monotonic timestamps from `POLYRUN_WORKER_PING_FILE`; record exit 125 when the last ping is stale. Idle applies only after a valid positive ping (use wall timeout until the first ping).
- Add `Polyrun::WorkerPing` (`ping!`, `ensure_interval_ping_thread!` when `POLYRUN_WORKER_PING_THREAD`). Add `Polyrun::RSpecSupport.install_worker_ping!` and `Polyrun::MinitestSupport.install_worker_ping!`; Polyrun Quick calls `WorkerPing.ping!` around each example. Parent creates ping paths under `tmp/polyrun/` and unlinks files after workers exit.
- Poll every live shard worker together when timeouts are enabled so idle and wall limits apply to all children, not only the first waiter.
- Split parallel worker teardown into `RunShardsParallelWait` and `RunShardsWorkerInterrupt`; keep spawn logic in `RunShardsParallelChildren`.
- Add `Polyrun::Log.orchestration_warn`; when `POLYRUN_ORCHESTRATION_STDERR=1`, copy one line to process `$stderr` if `Log.stderr` is not the same object (custom/null sinks).
- Wire `env_worker_timeout_sec` / `env_worker_idle_timeout_sec` into `ci-shard-run` plan context. Rescue `Interrupt` around `after_suite` in `run-shards` and `ci-shard` orchestration where suite hooks run.
- In `Polyrun::Hooks#run_phase`, rescue `Interrupt` for Ruby DSL and shell hook phases (return 130).
- Document worker timeout, idle ping, and `POLYRUN_ORCHESTRATION_STDERR` in `polyrun help`. Add `sig/polyrun/worker_ping.rbs` and extend `Polyrun::RSpecSupport` / `Polyrun::MinitestSupport` installer signatures.

## 1.4.2 (2026-04-24)

- Add richer HTML coverage reports: summary cards, group coverage, sortable file tables, project-relative paths, and per-file source detail.
- Refactor HTML coverage rendering into stdlib `ERB` templates with `_*.html.erb` partials and isolated `report.css` / `report.js` assets; inline assets into final standalone report.
- Fix `track_files` coverage scope in `Collector.finish`: keep only files matched by tracked globs, drop unrelated loaded runtime files, and add unloaded tracked files only for non-sharded runs.
- Add coverage specs for divergent `track_under` / `track_files` configs in serial and sharded finish paths; add `TrackFiles.keep_tracked_files`.

## 1.4.1 (2026-04-16)

- Add `polyrun merge-failures` and `run-shards --merge-failures` / `--merge-failures-output` / `--merge-failures-format`; merge per-worker JSONL under `tmp/polyrun_failures/polyrun-failure-fragment-*.jsonl` (or RSpec JSON via `-i`). Run merge after all workers exit, including when a shard failed (`--merge-coverage` still runs only after all shards succeed).
- Add `Polyrun::Reporting::FailureMerge`, `Polyrun::RSpecSupport.install_failure_fragments!`, and `Polyrun::Reporting::RspecFailureFragmentFormatter`; parent sets `POLYRUN_FAILURE_FRAGMENTS=1` on workers when merge-failures is enabled.
- Add optional `reporting:` in `polyrun.yml` and `Polyrun::Config#reporting` for merge-failures toggles and paths; honor `POLYRUN_MERGE_FAILURES`, `POLYRUN_MERGED_FAILURES_OUT`, `POLYRUN_MERGED_FAILURES_FORMAT`; set `POLYRUN_MERGED_FAILURES_PATH` for `after_suite` when merge wrote a file.
- On bad JSONL or non-RSpec JSON, raise `Polyrun::Error` with path and line where applicable; `merge-failures` exits 1 without a full stack trace; a failed merge after successful workers forces `run-shards` exit 1.
- Fix `run_shards_plan_ready_log` to take `cfg` so debug logging for merge-failures does not raise `NameError`.

## 1.4.0 (2026-04-16)

- Add `hooks:` in `polyrun.yml` — shell commands for `before_suite` / `after_suite`, `before_shard` / `after_shard`, `before_worker` / `after_worker` (RSpec-style YAML keys `before(:suite)`, `before(:all)`, `before(:each)` accepted). Wire hooks into `run-shards`, `parallel-rspec`, and `ci-shard-*`.
- Add `hooks.ruby` / `hooks.ruby_file` and `Polyrun::Hooks::Dsl` (`before(:suite)` … `after(:each)` blocks); worker Ruby hooks run in the child via `ruby -e` + `POLYRUN_HOOKS_RUBY_FILE`.
- Add `polyrun hook run <phase>` (`--shard` / `--total` optional). Set `POLYRUN_HOOKS_DISABLE=1` to skip hooks during orchestration only; `hook run` still executes.
- On `ci-shard-run` / `ci-shard-rspec`, skip automatic `before_suite` / `after_suite` when `POLYRUN_SHARD_TOTAL` > 1 (matrix); run suite hooks once via `polyrun hook run` or set `POLYRUN_HOOKS_SUITE_PER_MATRIX_JOB=1` to run them on every matrix job.
- Document hook phases, matrix vs suite, and `after_shard` ordering in `README.md`; list `Polyrun::Hooks` and `Polyrun::Hooks::Dsl` in the library section.

## 1.3.0 (2026-04-15)

- Add safe parsing for `ci-shard-run` / `ci-shard-rspec` `--shard-processes` and `--workers` (warn + exit 2 on missing or non-integer values).
- Fix `shard_child_env` when `matrix_total > 1` and `matrix_index` is nil: omit `POLYRUN_SHARD_MATRIX_*` and warn (avoid `Integer(nil)`).
- Document in `polyrun help` that `POLYRUN_SHARD_PROCESSES` and ci-shard `--workers` / `--shard-processes` are local processes per matrix job, distinct from `POLYRUN_WORKERS` / `run-shards`.
- BREAKING: Multi-worker shard runs may emit coverage JSON fragments whose basenames include `shard*` and `worker*` segments; `merge-coverage` still matches `polyrun-fragment-*.json`.

## 1.2.0 (2026-04-15)

- Add `polyrun config <dotted.path>` to print values from `Polyrun::Config::Effective` (same effective tree as runtime: arbitrary YAML paths, merged `prepare.env.<KEY>` as for `polyrun prepare`, resolved `partition.shard_index`, `partition.shard_total`, `partition.timing_granularity`, and `workers`).
- Memoize `Polyrun::Config::Effective.build` per thread (keyed by config path, object id, and env fingerprint) so repeated `dig` calls do not rebuild the merged tree.
- Add `DISPATCH_SUBCOMMAND_NAMES` and `IMPLICIT_PATH_EXCLUSION_TOKENS`; route implicit path-only argv against one list (includes `ci-shard-*`, `help`, `version`); add spec that dispatch names match `when` branches in `lib/polyrun/cli.rb`.
- Run `polyrun` with no subcommand to fan out parallel tests: pick RSpec (`start`), Minitest (`bundle exec rails test` or `bundle exec ruby -I test`), or Polyrun Quick (`bundle exec polyrun quick`) from `spec/**/*_spec.rb` vs `test/**/*_test.rb` vs Quick globs.
- Accept path-only argv (and optional `run-shards` options before paths, e.g. `--workers`) to shard those files without naming a subcommand; infer suite from `_spec.rb` / `_test.rb` vs other `.rb` files.
- Add optional `partition.suite` (`auto`, `rspec`, `minitest`, `quick`) when resolving globbed paths for `run-shards` / `parallel-rspec` / default runs.
- Document implicit argv (known subcommand first vs path-like implicit parallel) and parallel Quick `bundle exec` from app root in `polyrun help` and `examples/README.md`.
- Comment `detect_auto_suite` glob order in `lib/polyrun/partition/paths.rb` (RSpec/Minitest globs before Quick discovery).
- Remove redundant `OptionParser` from `polyrun config` (no options; banner only).

## 1.1.0 (2026-04-15)

- Add `ci-shard-run` / `ci-shard-rspec` for matrix-style sharding (one job per `POLYRUN_SHARD_INDEX` / `POLYRUN_SHARD_TOTAL`): resolve paths via the same plan as `polyrun plan`, then `exec` the given command with this shard’s paths (unlike `run-shards`, which fans out multiple workers on one host).
- Add experimental per-example partition timing: `partition.timing_granularity` / `--timing-granularity` (`file` default, `example` for `path:line` items), `POLYRUN_TIMING_GRANULARITY`, merged timing JSON with `absolute_path:line` keys, `TimingKeys.load_costs_json_file`, constraints matching pins/globs on the file part of locators, queue init support, and optional `Polyrun::Timing::RSpecExampleFormatter` plus `Polyrun::RSpecSupport.install_example_timing!`.
- Add `Polyrun::ProcessStdio.inherit_stdio_spawn_wait` and `spawn_wait` for subprocesses with inherited stdio (or temp-file capture when `silent: true`) to avoid Open3 pipe-thread noise on interrupt; used by prepare (shell / custom assets), `Prepare::Assets.precompile!`, and `Provision.prepare_template!` (`bin/rails db:prepare`). On failure, `db:prepare` / `assets:precompile` embed captured stdout/stderr in `Polyrun::Error` (truncated when huge).
- Refactor `polyrun plan` around `plan_command_compute_manifest` and `plan_command_build_manifest`; `cmd_plan` output stays aligned with `plan_command_compute_manifest` (tests guard drift).
- `TimingKeys.load_costs_json_file` accepts optional `root:` for key normalization; warns when two JSON keys normalize to the same entry with different seconds; `TimingKeys.canonical_file_path` / `normalize_locator` resolve directory symlinks so `/var/…` and `/private/var/…` (macOS) map to one key.
- `Polyrun::RSpecSupport.install_example_timing!(output_path:)` no longer sets `ENV` when an explicit path is passed; formatter uses `timing_output_path` (override or `ENV` / default filename).
- Fix noisy `IOError` / broken-pipe behavior when interrupting long-running prepare / Rails subprocesses that previously used `Open3.capture3`.

## 1.0.0 (2026-04-14)

- Initial stable release of Polyrun: parallel tests, SimpleCov-compatible coverage formatters, fixtures/snapshots, assets and DB provisioning with zero runtime gem dependencies.
- Add `polyrun` CLI with `plan`, `run-shards`, partition/load balancing, coverage merge and reporting, database helpers, queue helpers, and the Quick runner.
- Add coverage Rake tasks and YAML configuration for merged / Cobertura-style output.
- Add database command flows using `db:prepare` (replacing earlier `db:migrate`-only paths) for provisioning-style runs.
- Implement graceful shutdown for worker processes in `run_shards` when the parent is interrupted.
- Expand Quick runner defaults and parallel shard database creation.
- Add examples tree, specs for merge and queue behavior, and docs for cwd-relative configuration.
- Add RSpec suite, RuboCop (including a FileLength cop), YAML templates, and a `bin/release` script.
- Add RBS signatures under `sig/` and validate them in CI; expand documentation and specs.
