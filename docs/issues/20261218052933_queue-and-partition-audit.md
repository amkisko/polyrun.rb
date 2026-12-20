# Queue recovery and partition pressure

## Participants

Andrei Makarov (@amkisko)

## Decisions

Review the main gem from path selection through timing, constraints, dispatch, durable leases and reports at `85f0375`. Prioritize work loss and cross-queue effects. Use disposable local state and keep the standard library dependency boundary. Exercise process interruption under a working exclusive file lock. Power loss, independent NFS clients, Legacy, hosted CI and database provisioning were outside the exercise.

The initial pressure candidates were repeated path resolution, repeated totals, per-pattern expansion, full report sorts, diagnostics sets, LPT sort keys and heap pairs. Require equivalent manifests and reports before accepting work on a candidate.

## Effects

### Findings and regressions

All listed failures were reproduced locally with high confidence.

- High, store. A claim drained chunks before recording recovery data. After an interrupted partial acknowledgement, two completed paths counted as three. A worker reclaim left three leases instead of one. Record original chunks before claim, treat lease publication as the commit point and restore on earlier interruption. For acknowledgement and reclaim, publish absolute outcomes including log offsets under the same lock. Apply only the missing suffix of a matching log record. Preserve conflicting evidence and stop.
- High, assignment. A balanced saved map overrode two hard pins. A relative file pin missed a normalized example under a symlink root. Missing constraint files silently allowed a plan. Check current pins and serial rules before saved placement, resolve relative names for absolute locators and reject unusable constraint files. This applies to plan, matrix planning, local sharding and queue initialization. Within a matrix cell local queue workers still pull dynamically.
- Medium, storage isolation, confirmed. Fingerprint `glob/queue-root/file_store_pending/chunks`. A caller selecting a queue name containing pattern syntax could consume a neighboring queue's work under the wrong lock. In a disposable pair of queues, `run[1]` returned the item from `run1`. FileStore passed the whole path to Dir.glob and rewrote or removed the matched chunk. Likelihood is low and impact is medium. Both directories must be accessible to the process. No additional privileges were observed. Enumerate filenames relative to the literal directory. The two-queue spec checks both results.
- Medium, completion. One request for two copies of a single held path succeeded. A single acknowledgement could remove both copies of a repeated path. Validate and subtract occurrence counts. Initialization now checks existing state inside the lock and refuses remnants after interruption.
- Medium, reporting. Equal weights retained input order instead of sorting by path. Sort by descending weight and ascending path, requesting only the top entries needed by the CLI. The earlier object identity test established memoization alone. The new examples check paths, totals, refusal, interruption and recovery.
- Medium, store, follow-up. Interrupting lease publication left a claim absent from the ledger. Reopening after a second interruption during old claim recovery also failed. Preserve the ledger update with the claim and make the conversion of old claim records repeatable. Invalid retry data, incomplete intents and conflicting logs stop processing. Before upgrading a shared queue, finish outstanding operations with the previous version and stop all writers. Old interrupted acknowledgement and reclaim intents lack offsets and final counts. The new reader refuses those ambiguous records. Retain the queue files for reconciliation.

Queue files are authoritative for progress. A missing queue cannot be restored from a plan alone. A fresh queue from the path list and timing data can repeat work. A lost claim reply leaves a published lease for normal reclaim. The retry limit still applies per path. Atomic file replacement does not make the worker command exactly once.

### Pressure results

Run on Darwin arm64, MRI 4.0.10. The [raw series](../../benchmarks/partition-episode.json) include UTC bounds, source digests, paired controls, failures and the integrated check. This episode uses a partition workload separate from the coverage and quality gates. Network was `not_in_scope`. Process CPU is the energy proxy. Peak RSS from `wait4` covers the process lifetime including the fixture. The partition fixture and report stayed in memory. No remote load, soak or physical energy measurement.

- Calibrate with `python3 tmp/dec18/run.py calibrate`. The stage p95 checks recovered 19, 119 and 219 microseconds. The direct sample separated build, assignment and reporting from wall and CPU totals. The retained Ruby probe runs with `ruby -Ilib benchmarks/partition.rb 1536 calibrate`.
- Run `python3 tmp/dec18/run.py baseline` and `python3 tmp/dec18/run.py stress`. Each fresh process ran one warmup and three measured plans with eight manifests and diagnostics per plan. Scale 384 to 1536 paths. Each load used three processes. Alternate control and candidate order for each pair. The stage p95 is the maximum of three repetitions. Aggregate wall and CPU include checking and hashing results.
- The initial proposal used the maximum stress sample times 1.15 for each series. Compare medians. Tighten allocated objects against the previous control median before each trial. The local driver ran `python3 tmp/dec18/run.py cN ratio` with N and ratio below. Each row gives the only primary series, allocated objects, as measured / limit. No limits increased.
- 1, 0.80. Cache locator keys per plan. 423194 / 830992 passed.
- 2, 0.92. Share those keys with timing and saved assignments. 368465 / 389338 passed allocation, build failed at 40993 microseconds.
- 3, 0.96. Resolve each existing parent directory once per plan. 358624 / 353720 failed allocation. Build passed.
- 4, 0.80. Remove repeated expansion inside each matching rule. 174527 / 287158 passed.
- 5, 0.98. Derive file variants only for possible locators. 169930 / 171278 passed.
- 6, 0.98. Sort weight and path pairs directly. 165184 / 166527 passed.
- 7, 0.98. Update the lightest shard in place. 160836 / 162124 passed.
- 8, 0.98. Select bounded report rows. 156706 / 157707 passed.
- 9, 0.96. Bypass glob evaluation for literal pins. 147181 / 150437 passed.
- 10, 0.96. Avoid duplicate relative variants and reuse literals. 128466 / 141293 passed.
- Stop after ten changes. The five-process integrated gate `python3 tmp/dec18/final.py integrated` passed all recorded limits. The median for three 1536-path runs went from 1225.495 to 59.337 ms wall, 1222.022 to 59.141 ms CPU and 1038739 to 128484 allocations. RSS was 23707648 and 23642112 bytes. No directional memory claim. The output digest stayed identical. Further caching of totals risks stale results for mutable shard arrays. The probe does not time CLI startup or loading timing JSON. No continuous gate changed.
- The checkout-local scripts under `tmp/dec18` were one-off drivers. To repeat the final workload, run `ruby -Ilib benchmarks/partition.rb 384` and `ruby -Ilib benchmarks/partition.rb 1536` in at least three fresh processes each. Compare the median series with the integrated limits in the raw record. Read peak RSS from the OS for each process.

### Queue cost and scope

- `python3 tmp/dec18/queue.py 1` alternated three fresh processes per version at 264 and 1056 paths. Each initialized a local queue, claimed batches of 11 and acknowledged every path after warming up on 22 paths. The 1056-path allocation median rose from 59059 to 63213 on the first revision. Restricting log reconstruction to replay reduced it to 61197. Reusing frozen literals brought it to 56354. Final paired wall medians were 168.996 and 165.998 ms. Both produced 82004 bytes of queue files. The snapshot can still grow with outstanding leases and the size of touched chunks.
- `ruby -Ilib tmp/dec18/queue.rb 4213 8` drained 4213 paths with eight forked workers. Each input occurred once in completion records, with no pending paths or leases. This is a correctness observation only.
- `ruby -Itmp/dec18/base/lib tmp/dec18/equivalent.rb` and `ruby -Ilib tmp/dec18/equivalent.rb` produced identical digests for 300 seeded LPT plans with ties, pins and globs.
- `gem build polyrun.gemspec --output tmp/dec18/before.gem` and `gem build polyrun.gemspec --output tmp/dec18/after.gem` produced 201728 and 202240 compressed bytes. No runtime package changes.

### Surface and boundaries

At 60 columns with TERM=dumb, plan returned 0 for populated and empty shards, and 2 for missing input and a missing constraints file. The errors identify the missing input. The JSON line and absolute error path can wrap. The command has no loading or interactive state. A human terminal and assistive technology review remains open.

The operator controls configuration, runner and local directory permissions. Terminal diagnostics and manifests expose file paths. Queue leases and logs persist path, worker, lease and timestamp data for local readers until the operator clears the directory. These identifiers correlate workers and runs. Worker labels alone do not authenticate operating system users. No account lifecycle, HTTP identity, browser, cloud deployment, learned system or native extension boundary exists on the measured Ruby path. The test workflow consumes the tracked spec list. Native coverage, release permissions and other service integrations were outside this focused review.

### Verification

- `bundle exec rspec spec/polyrun/queue/file_store_recovery_spec.rb --format progress` failed nine new cases in the first round. The expanded run in the checkout of the original source failed eleven. The second round exposed three further failures on the intermediate revision. An additional old claim replay test failed once before the second recovery fix. The last focused recovery run passed 13 examples.
- `bundle exec rspec spec/polyrun/queue/file_store_isolation_spec.rb --format progress` failed five examples on the original source and one during hardening. The final focused run passed all five.
- `bundle exec rspec spec/polyrun/partition/plan_spec.rb spec/polyrun/cli_plan_spec.rb --format progress` failed five of 35 examples before fixing assignment and reporting. `bundle exec rspec spec/polyrun/partition spec/polyrun/queue spec/polyrun/cli*queue* spec/polyrun/cli_plan_spec.rb --format progress` passed 185 examples after the changes.
- `ruby -Ilib tmp/dec18/crash.rb` passed 30 forked interruption cases. The child exited immediately before or after a selected rename during claim, full or partial acknowledgement or reclaim. Each fixture used 516 paths including multibyte names and a batch of 503. Two cases also truncated the completion log mid-record. The parent reopened twice, reclaimed the outstanding lease, drained remaining paths and compared all completion records with the input.
- `bundle exec rspec --format json --out tmp/dec18/rspec.json` reported 994 examples, zero failures and nine pending. The optional profile failed when an earlier example had already started coverage. Each benchmark now stops only the session it started. `STACKPROF=1 BENCH_FILES=5 BENCH_LINES=10 BENCH_PEEK_REPS=3 BENCH_PROF_ITERATIONS=10 bundle exec rspec --order defined spec/performance/benchmark_spec.rb:13 spec/performance/profiling_spec.rb:37 --format progress` went from one failure to two passes. Both also passed with an active caller-owned session that remained running.
- `POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/dec18/optional2.json` passed 14 examples with zero pending using the Command Line Tools and macOS 26.5 SDK. `ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format progress` passed both remaining optional examples with the installed ActiveSupport.
- `bundle exec rspec --format json --out tmp/dec18/final-rspec.json` after the profiling fix reported 994 examples, zero failures, nine pending and zero errors outside examples. All nine pending examples passed in the separate runs above.
- `bundle exec rubocop --cache false` inspected 424 files with no offenses. `bundle exec rbs -I sig validate` and `git diff --check` exited 0.

## Next

- Include the [branch coverage correction](../changelogs/20261219104040_executable-contracts.md) with the queue fixes in [3.3.0](../changelogs/20261219235534_release-3-3-0.md).

## Source

- [Shard layouts](../../rfcs/0003-shard-layouts.md)
- [Earlier recovery changes](../changelogs/20261021192843_audit-deferred-queue-workers-coverage.md)
- [Partition workload](../../benchmarks/partition.rb)
