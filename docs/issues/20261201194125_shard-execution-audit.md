# Shard execution audit and pressure measurements

## Participants

Andrei Makarov

## Decisions

The audit covered preparation, local and CI matrix sharding, worker launch and cleanup, output routing, and the reported status. The compatibility checks exercised installed Polyrun gems and the Legacy CLI from the checkout.

The caller supplies the command, project configuration, and output destinations. Polyrun manages worker process groups and reports the status of each worker. In the audited failure cases, the main CLI returns 1 for the run and reports worker status 124 for a wall timeout or 125 for an idle timeout. Legacy returns the first failure in shard order, or 124 if the run times out.

Diagnostics and rerun commands expose shard indices, PIDs, file paths, and command arguments in the terminal or CI log. Per-shard logs capture worker stdout and stderr. The benchmarks used local files and subprocesses. They measured CPU time as a proxy for energy use.

## Effects

### Fixes

- Legacy's process launcher used a splat followed by an argument and a `rescue` inside a block. MRI 1.8.7 could not parse the file. The revised launcher passed the Legacy smoke check on that interpreter. When run through Bundler, the smoke harness restores the environment that preceded Bundler before invoking the target Ruby. Legacy workers inherit the application's environment unless the caller overrides it.
- If `Process.spawn` fails, Legacy records the failure directly. It reports a missing worker executable in the shard log when configured and returns 127 if that failure determines the run status. Preparation launch failures return 2. With timeout monitoring enabled, Legacy tracks the failure with the lowest shard index in constant space.
- On JRuby, both CLIs invoke the preparation command only after changing to the configured directory. A missing-directory probe returned 1 in the main CLI and 2 in Legacy. The marker file stayed absent in both runs. [JRuby reproduction](../dependencies/20261201194125_jruby-spawn-chdir-failure.md)
- The main CLI checks the earliest wall deadline on each poll and scans pending workers once for enabled idle timeouts. It caps the wait before the next poll at the time remaining to the earliest wall deadline. When it reaps a worker terminated by `SIGTERM`, it reports worker status 143. On timeout, the CLI stops workers still running and flushes their logs before running teardown. It opens each log before launching its worker.
- The log forwarder formats one prefix per read chunk and skips data it has already scanned for a newline. With live output disabled, carriage-return progress stays in the log. When a command with captured output fails, Polyrun reads up to 32,768 bytes from the end of each stream. The temporary files still contain the full output.

### Measurements

The sampler recovered 95th-percentile (p95) values of 1, 4, and 9 ms from synthetic inputs and recorded wall and CPU time separately. Each comparison ran on MRI 4.0.2 on Darwin arm64. Each variant used five fresh processes, with one warmup per process and alternating variant order. The reported p95s are medians of the five samples. Peak RSS covers the full lifetime of the measurement process, including its fixture. Worker processes are outside that measurement. The configured loads, repetitions, metrics, and thresholds were recorded locally for all 11 iterations. The comparisons below identify the baseline and final measurement for each reported result.

- At 768 synthetic worker records, timeout scanning took 18.265 ms before the fixes and 0.021 ms in the integrated run. The scan omits `waitpid` and heartbeat file I/O. With eight actual workers and a 50 ms deadline, the CLI run took 251 ms before the fixes and 59 ms in the integrated run. Both comparisons use p95.
- For 64 attempts to launch the same missing executable, Legacy's p95 fell from 207 ms with the environment fix alone to 89 ms with all accepted changes. For 8,192 synthetic failed launches, peak RSS fell from 85.4 MB when keeping a result for each shard to 39.7 MB with all accepted changes.
- For 8,192 short output lines, forwarding p95 fell from 632 ms before the fixes to 21 ms in the integrated run. For a single 4 MiB line, it fell from 41.5 ms with prefix reuse alone to 3.7 ms in the integrated run. The `each_line` variant made short lines faster and long lines slower. The final implementation keeps the version that scans from the end of the previously checked data.
- When a failed command wrote 32 MiB to each stream, parent peak RSS fell from 88.4 MB to 21.6 MB. Both runs wrote 64 MiB to temporary files.
- The packaged archives retained their baseline sizes. The `polyrun` Ruby gem was 200,704 bytes, the Java gem was 198,144 bytes, and `polyrun-legacy` was 28,672 bytes.

The checkout-local probe used `tmp/shard-audit-base` for the pre-fix process and output code. The comparison and calibration commands ran from the checkout root.

```sh
python3 tmp/shard-audit/sample.py calibrate 1 1 1 .
python3 tmp/shard-audit/sample.py timeout_scan 768 100 5 tmp/shard-audit-base .
python3 tmp/shard-audit/sample.py failure_capture 33554432 3 5 tmp/shard-audit-base .
```

### Validation

- `bundle exec rspec spec/polyrun/{process_stdio,cli_prepare,cli_prepare_extra,cli_run_shards_worker_output,cli_run_shards_worker_timeouts,worker_output,gemspec}_spec.rb legacy/spec` passed 88 examples.
- `bundle exec rspec --options /dev/null legacy/spec` passed 39 examples on MRI 4.0.2. With `POLYRUN_LEGACY_RUBY` set to the target executable, the same suite passed 39 examples with CLI subprocesses on MRI 1.8.7, JRuby 10.0.8.0, and TruffleRuby Native 40.1.0. RSpec itself ran on MRI 4.0.2.
- `POLYRUN_LEGACY_RUBY=<interpreter> make smoke-legacy` passed on MRI 1.8.7, 3.4.13, and 4.0.2, JRuby 10.0.8.0, and TruffleRuby Native 40.1.0. `bundle exec make smoke-legacy` also passed with MRI 1.8.7 as the target interpreter.
- `ruby usr/bin/release.rb --build-only --output <artifacts>` built the main Ruby and Java gems. `gem build --strict polyrun-legacy.gemspec --output <artifact>` built the Legacy gem from `legacy/`. `POLYRUN_ENGINE_RUBY=<interpreter> ruby usr/scripts/smoke_polyrun_engine.rb <artifacts>` passed with MRI 3.4.13 and 4.0.2, TruffleRuby Native 40.1.0, and JRuby 10.0.8.0. On MRI 1.8.7, the installed Legacy executable returned paths `a` and `c` for `plan --total 2 a b c`.
- `make native-extension` succeeded with the Xcode 26.2 SDK. `bundle exec rbs -I sig validate` and `git diff --check` passed. `bundle exec rubocop` checked 413 files without offenses.
- The full `bundle exec rspec` run of the working tree failed at `spec/polyrun/quality/configuration_spec.rb:53`. The example expected `BASELINE_FAILED` with a 1 ms timeout, while the concurrent mutation runner gives the baseline at least five seconds. The configuration example now asserts CLI timeout override as mutation `TIMEOUT` without `BASELINE_FAILED`, matching `native_mutation_spec` and the 3.2.0 changelog.
- In an isolated checkout with the audit changes and the previous mutation runner and spec, `bundle exec rspec --seed 17409 --format json --out ../isolated-rspec-final.json` reported 944 examples, zero failures, and seven pending. A full run with a different seed failed in the measurement CLI. That example passed when rerun individually in both checkouts.

The terminal check covered sparse output, launch and timeout errors, and a final line without a newline. The diagnostic identifies the failed shard, and its log contains the final output before teardown. With `COLUMNS=80 TERM=dumb`, the main CLI returned 1 and reported worker status 124. Its rerun command exceeded 80 columns. Legacy returned 124.

## Next

Verify the advisory compatibility workflow on hosted Linux and rerun the directory-change probe when updating JRuby.

## Source

- [Polyrun Legacy implementation](20261201151300_polyrun-legacy.md)
- [Alternative Ruby workflow](../../.github/workflows/alternative-rubies.yml)
