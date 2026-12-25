# Pressure benchmarking binding (polyrun)

- measure command: `env -u BUNDLE_PATH SCENARIO=measure bundle exec ruby benchmarks/cooker.rb`
- self-test command: `env -u BUNDLE_PATH SCENARIO=calibrate bundle exec ruby benchmarks/cooker.rb`
- ceilings file: `benchmarks/ceilings.json`
- load axis: coverage fragment count × files × lines (`MERGE_FRAGMENTS`, `MERGE_FILES`, `MERGE_LINES`)
- samples-per-load default: 3 (`SAMPLES`)
- min episode iterations: 10 (`COOKER_N`)
- propose-basis: median × headroom 1.15 for `wall_s`, `cpu_s`, `allocated_objects`, `storage_delta_bytes`
- Memory probe class: `process_lifetime`
- network: `not_in_scope` (local disk fixtures only)
- primary series default: `allocated_objects` (hot-path merge cost)
- gate / propose / write: `SCENARIO=gate|propose|write` on `benchmarks/cooker.rb`

For the coverage gate use `make bench-cooker-gate`. Direct gate and write invocations must specify the stress dimensions, currently `MERGE_FILES=60 MERGE_LINES=80 MERGE_FRAGMENTS=10`. Write verifies the requested ceilings with fresh samples before saving them. Each gate sample must reproduce the stored digest of the merged output.

The measured loop includes fixture generation, disk I/O, merging and result hashing. The [December audit](../docs/issues/20261225094021_pressure-regression-checks.md) changed fixture generation and added hashing while retaining the existing ceilings. Compare merge costs only under the same harness.

## Mathematical contract checks

Run from the checkout. The normal RSpec suite includes the contract examples. CI also runs the operator mutations selected by the `contracts` suite and tests branch collection with a freshly compiled extension.

```sh
make native-extension
bundle exec rspec spec/polyrun/coverage/branch_contract_spec.rb spec/polyrun/partition/placement_contract_spec.rb spec/polyrun/queue/history_contract_spec.rb spec/polyrun/queue/file_store_recovery_spec.rb spec/polyrun/queue/retry_accounting_spec.rb spec/polyrun/queue/retry_drain_spec.rb spec/polyrun/queue/checkpoint_reads_spec.rb spec/polyrun/queue/mixed_retry_spec.rb spec/polyrun/timing/stats_spec.rb --format progress
mkdir -p tmp
bundle exec polyrun --suite contracts mutate
```

Read `tmp/mutation-contracts.json`. Check the clean baseline, each changed expression and the actual RSpec failure. A setup error with exit 1 can otherwise count as a detection. The selection covers arithmetic and comparisons in twelve methods including counter validation, clock ties, cache reuse and quarantine ownership. Check the detected subjects after moving a comparison to another method. The suite does not generate arbitrary file corruption, process interruptions or omitted method calls. The queue specs inject those recovery cases separately.

## HRW placement and branch merge pressure

This local benchmark requires the compiled extension. Run on a quiet host. The recorded limits are specific to the machine class and Ruby in [contracts-episode.json](contracts-episode.json).

```sh
ruby -Ilib benchmarks/contracts.rb calibrate 256
ruby -Ilib benchmarks/contracts.rb measure 256
ruby -Ilib benchmarks/contracts.rb measure 1024
ruby -Ilib benchmarks/contracts.rb gate
ruby -Ilib benchmarks/contracts.rb resources
```

- Each path adds one file to each of three in-memory coverage fragments and both eight-shard HRW plans. Use fixed seed 42, full scores and the penalties in [the probe](contracts.rb). Check worker membership, count conservation and the digest of assignments and serialized coverage.
- Calibration must recover the synthetic stage p95 values 19, 119 and 219 and separate measured stages from aggregate wall time. One process warms up once and measures three repetitions. Stage p95 is the maximum of those three repetitions. Aggregate wall and process CPU include checking and hashing results. Times are microseconds. Process CPU is the energy proxy.
- A single `measure` is an observation. For comparisons alternate at least three fresh processes per revision and load. Both gates calibrate, then take medians across three fresh processes at the recorded stress load. Both return nonzero on a changed digest or excess allocations. `resources` also checks every recorded time, peak RSS and storage limit. It needs the OS time utility with its resource counters available. Peak RSS covers process lifetime including fixtures. The measured workload writes no fixture files and uses no network.
- For a new episode propose the maximum stress sample times 1.15 per series. Tighten one primary limit per trial against its paired control. Keep the prior limit when tighter. Reject a change on any failed series or changed answer. Run at least ten trials, then check the integrated revision separately. Promote new samples and ceilings only after review. The commands above never overwrite the historical episode.

See the [investigation](../docs/issues/20261219102146_branch-coverage-and-partition-checks.md) for before and after results and the control mutation command.

## Queue state space and scheduling quality

```sh
bundle exec rspec spec/polyrun/queue/{state_space,process_recovery,lease_deadline}_spec.rb spec/polyrun/partition/scheduling_spec.rb spec/polyrun/timing --format progress
ruby -Ilib benchmarks/scheduling.rb
ruby -Ilib benchmarks/scheduling.rb --ordered
```

The queue check visits each abstract state in breadth-first order. It executes a shortest prefix to the source state and then the edge under test on a fresh file queue. A mismatch prints that trace. The two inputs are `[a,b]` and `[a,a]`. Each of two workers may hold one lease, claim one or two available paths, acknowledge one occurrence or the whole lease, or return it. The retry limit is two per path. The test reopens twice and completes the remaining work with successful acknowledgements. Separate examples cover stale identifiers, fractional timeouts, competing processes and interrupted writes. Process tests require fork.

The default scheduling report enumerates 126 sorted weight vectors. The regression check uses `--ordered` for all 3,125 assignments of integer costs 1 through 5 to paths a through e, with two and three workers. For each vector enumerate every legal assignment independently of the planner. Compare the maximum worker load to the smallest feasible maximum. Each row gives the optimum hit count, worst ratio and a witness. Ratios and mean absolute peak errors use exact fractions.

- Use seed 42 for HRW. Stable placement starts with cyclic assignment and the default threshold of 1.30. The pinned planner forces d and e onto worker zero. Compare it with the constrained optimum. The separate `pin_cost` ratio divides that optimum by the unconstrained optimum.
- The stale forecast rotates the five durations left by two places. Score the resulting plan with the original durations. The peak error is the absolute difference between predicted and observed maximum loads, averaged over vectors.
- For two successful RSpec JSON reports run `ruby -Ilib benchmarks/scheduling.rb --replay TRAIN.json HOLDOUT.json`. Generate each with `bundle exec rspec --format json --out FILE.json` on comparable checkouts. The probe sums passing example durations rounded to microseconds per file, reports overlap, and scores only shared file paths. It builds assignments from training times and sums holdout times on those same assignments. The hindsight LPT comparison uses holdout data for both steps. These estimates omit parallel contention and suite setup. File names stay local.

## Rolling forecasts

Run `ruby -Ilib benchmarks/forecast.rb --sample` to replay the [recorded runs](forecast-sample.json). For new measurements pass successful RSpec JSON reports in chronological order, for example `ruby -Ilib benchmarks/forecast.rb first.json second.json third.json`. The output contains one comparison per holdout after the first run. Each comparison uses files shared across the reports so far. The first comparison has only one past observation per file, so the five forecasts agree by construction.

Compare `peaks_us` on the same holdout and worker count. A lower value means less work on the busiest worker under the sequential replay assumptions. `lower_us` and `upper_us` bound the optimum. `mae_us` measures average absolute error per file and `variation` measures changes in relative work shares. See the [methods and limitations](../docs/issues/20261219114347_mathematical-checks-for-batches-and-forecasts.md). Run `bundle exec rspec spec/polyrun/partition/forecast_spec.rb` for the deterministic controls.

## Timing merge, ranking and cost loading

```sh
ruby -Ilib benchmarks/timing.rb calibrate 512
ruby -Ilib benchmarks/timing.rb measure 512
ruby -Ilib benchmarks/timing.rb measure 2048
ruby -Ilib benchmarks/timing.rb gate
ruby -Ilib benchmarks/timing.rb resources
```

Use the [timing episode](timing-episode.json) on the recorded host class. The load axis is paths per fragment. Three JSON fragments supply scalar, repeated and alternating empty or observed entries. The stages measure merge, ranking, and serialization plus cost reload. Storage covers the three inputs and merged output. The workload is local. The probe checks the expected means, p95 values, runs and weights, then compares a digest including the ranking.

Follow the HRW procedure above for calibration, process lifetime RSS, CPU, samples, headroom and the ten-trial minimum. The initial limits are the rounded maximum of five stress samples times 1.15. Each trial caps allocations at the smaller of the prior limit and 99.9% of its paired control median rounded down. Keep the candidate only if every median passes and every digest agrees. Record the raw samples and review the integrated run before updating the episode. The two gates are read-only. Machine-dependent resource ceilings are local. The finite correctness checks run in the regular test suite.

## JUnit conversion

```sh
ruby -Ilib benchmarks/junit.rb calibrate 512
ruby -Ilib benchmarks/junit.rb measure 512
ruby -Ilib benchmarks/junit.rb measure 2048
ruby -Ilib benchmarks/junit.rb gate
ruby -Ilib benchmarks/junit.rb resources
```

Use the [JUnit episode](junit-episode.json) and the timing procedure above. Scale by multiples of four examples. Half pass, a quarter fail and a quarter are pending. One additional suite error exercises the RSpec counter. The fixture fixes the rendered hostname. Each process warms up once and measures three conversions. Stage p95 is the maximum of those three observations. Parse includes JSON decoding and validation. XML, CSV and Markdown each have their own clock. Whole-loop CPU, wall time and allocations include assertions and hashing. Output bytes cover one conversion across all formats. No report goes to disk or over the network. Peak RSS covers the process lifetime.

`gate` compares the median allocation count of three fresh processes and each output digest. `resources` also checks the remaining ceilings on a comparable, idle host. Both calibrate first. Neither changes the episode. Compare all stages with the same input and require matching answers before interpreting a cost change. See the [outcome audit](../docs/issues/20261219120158_worker-and-report-outcomes.md) for correctness checks independent of the digest.

## Publishing merged reports

```sh
ruby -Ilib benchmarks/publication.rb calibrate 512
ruby -Ilib benchmarks/publication.rb measure 512
ruby -Ilib benchmarks/publication.rb measure 2048
ruby -Ilib benchmarks/publication.rb gate
ruby -Ilib benchmarks/publication.rb resources
```

Use the [publication episode](publication-episode.json) with the same sample counts, median checks, process lifetime RSS and allocation limits procedure as JUnit conversion. The load is total canonical cases, a positive multiple of 16 divided equally among four input files and four statuses. Each stage reads all inputs, validates and merges them, then renders and replaces one output file. The three stage p95 values cover XML, CSV and Markdown separately. The aggregate includes readback, checks and hashing. Normalize the machine name in XML and Markdown before hashing. No report leaves the temporary directory.

Storage counts the four inputs and three final files. During replacement the old and new report may both occupy space. Allow enough space for the largest temporary output. There is no network cost. The [audit](../docs/issues/20261219123314_queue-overlap-and-report-publication.md) records accepted and rejected changes. Run `bundle exec rspec spec/polyrun/reporting/junit_publication_spec.rb` to exercise interrupted writes and missing inputs.

## Lease scans and recovery

```sh
ruby -Ilib benchmarks/leases.rb calibrate 512
ruby -Ilib benchmarks/leases.rb measure 512
ruby -Ilib benchmarks/leases.rb measure 2048
ruby -Ilib benchmarks/leases.rb gate
ruby -Ilib benchmarks/leases.rb resources
```

Use the [lease episode](leases-episode.json) with the same allocation ratchet, sampling and process lifetime RSS policy as the timing benchmark. Leave `POLYRUN_QUEUE_MAX_ATTEMPTS` unset. Scale the number of single-path leases on disk across eight worker labels. Create four local fixtures per process, one warmup and three measured. Synthetic timestamps cover whole seconds and fractional seconds. All leases are idle and expired. This is a recovery workload. Use the [active lease checks](../spec/polyrun/queue/active_lease_spec.rb) for actual command contention.

Measure detailed status, reclaim and replacement claim separately. Each stage reports the maximum of three observations as p95. Verify each age against the wall-clock bounds around its read. Compare the digest of stable lease details and ordered replacement paths. Whole-loop CPU, time and allocations include verification and hashing. Storage covers final files in all four fixtures. No network calls. Use the read-only gates on a comparable idle machine. `gate` compares the digest and allocation count. `resources` checks all series. See the [audit](../docs/issues/20261219161736_active-leases-and-durable-reports.md) for the initial time overrun, recovery and write costs.

## Recovered queue pressure

```sh
ruby -Ilib benchmarks/backlog.rb calibrate 512
ruby -Ilib benchmarks/backlog.rb measure 512
ruby -Ilib benchmarks/backlog.rb measure 2048
ruby -Ilib benchmarks/backlog.rb gate
ruby -Ilib benchmarks/backlog.rb resources
ruby -Ilib benchmarks/queue_endurance.rb 2048 4
```

Leave `POLYRUN_QUEUE_MAX_ATTEMPTS` unset. Follow the timing procedure for paired trials and gates. The [episode](backlog-episode.json) records the source digests, calibration, samples, limits and independent checks. Each process warms up on a separate fixture. Claim and return the entire queue before starting the timer. Measure 24 single-path claims and acknowledgements, including path comparisons. Each stage p95 is observation 23 in ascending order. Check the completion sequence and final counts after timing. Count final file bytes in the measured queue only. Peak RSS includes both fixtures. This measures early work after recovery.

The endurance command drains a fresh queue and a separately recovered queue. Four forked consumers claim and acknowledge one path at a time. The test requires the multiset of claimed paths and the completion log to each equal the input, with zero leases and zero pending paths. Compare three alternating process pairs using the same script and changing only the library load path. Keep each JSON line. Wall time includes process startup and reading worker results. First and last quarter p95 include lock waits. Order operations by start time. These samples do not isolate lock time or run external commands. File sizes exclude worker results and temporary files.

## Retry accounting

```sh
ruby -Ilib benchmarks/retries.rb calibrate 512
ruby -Ilib benchmarks/retries.rb measure 512
ruby -Ilib benchmarks/retries.rb measure 2048
ruby -Ilib benchmarks/retries.rb gate
ruby -Ilib benchmarks/retries.rb resources
for size in 0 32 2048; do
  ruby -Ilib benchmarks/retries.rb measure "$size"
  ruby -Ilib benchmarks/retries.rb writes "$size"
done
```

Follow the timing trial and gate procedure above. Scale the number of distinct paths quarantined after two reclaims. Every sample starts with the same 24 pending paths. Claim and acknowledge 12 singletons, return the remaining 12 as a batch, then claim and acknowledge those individually. Use a separate warmup fixture. The two acknowledgement p95 values are each the maximum of 12 observations. Wall, CPU and allocations cover the whole sequence including the intervening batch claim and reclaim. Verify the input order, completions, failure identities, counters and final status after timing. Measure final files in the measured queue only. Peak RSS includes both fixtures. No network traffic.

Use the [episode](retries-episode.json) for the read-only limits and the [audit](../docs/issues/20261219165832_retry-accounting-and-write-cost.md) for before and after results. Run the loop three times per library, alternating library order and varying the size order. To compare another checkout, replace `-Ilib` with that checkout's library path. Require the same output digest per size. Run `writes` separately. It sums replacement file lengths for `intent.json` and `path_attempts.json` during each group of 12 claims and acknowledgements, excluding the intervening reclaim. A missing entry means zero bytes. This counts logical writes to two files only. Filesystem journaling, actual device bytes and other queue files are outside that metric.

## Draining retried work

```sh
ruby -Ilib benchmarks/drain.rb calibrate 64
ruby -Ilib benchmarks/drain.rb measure 64
ruby -Ilib benchmarks/drain.rb measure 256
ruby -Ilib benchmarks/drain.rb gate
ruby -Ilib benchmarks/drain.rb resources
ruby -Ilib benchmarks/drain.rb growth
for size in 128 256 512 1024; do
  for batch in 1 16 64; do
    ruby -Ilib benchmarks/drain.rb writes "$size" "$batch"
  done
done
```

The [drain episode](drain-episode.json) covers a single consumer after every fixed-width path has been reclaimed once. The limit is two. A complete drain must preserve order, record each completion once, clear the retry counters and leave no failed, pending or leased work. The digest covers the final status, counters and completion sequence. Use the same probe with each library. Run at least three alternating pairs per size and batch. Compare full-loop timings separately with `ruby -Ilib benchmarks/drain.rb measure 512 16`, also using batches of 1 and 64.

The default batch is four. Timing covers all claims and acknowledgements, including checking each reply. Readback and the independent warmup fixture are outside the timer. Stage p95 uses nearest rank within a drain. Storage covers final files in the measured queue. Process lifetime RSS includes both fixtures. The timing trial procedure applies with a CPU target of 99 percent of the paired control median for the first trial and an allocation target of 99.9 percent thereafter. Keep the smaller of the previous limit and the target rounded down. Use the read-only gates on a comparable idle host.

Run `writes` separately. It totals logical file replacement bytes for `intent.json`, `queue.json` and `path_attempts.json` after setup. The separate `reads` field counts bytes returned by `File.read` and `File.binread` for `path_attempts.json` and `done.jsonl` during the drain. These metrics exclude verification, pending and lease files, log appends and physical device traffic.

The `growth` command repeats the 512 and 1,024 path cases three times each at batch 16 and requires each digest to match. The median must fit the recorded write budget for that size, the rounded maximum of the original three integrated observations times 1.15. Run from the checkout root. The [audit](../docs/issues/20261219174902_draining-retried-work.md) distinguishes write savings from remaining read costs.

## Retry checkpoint reads

```sh
ruby -Ilib benchmarks/retry_reads.rb calibrate 64
ruby -Ilib benchmarks/retry_reads.rb gate
ruby -Ilib benchmarks/retry_reads.rb reopen 256 4
ruby -Ilib benchmarks/retry_reads.rb profile 256 4
ruby -Ilib benchmarks/retry_reads.rb profile 512 16
ruby -Ilib benchmarks/retry_reads.rb profile 1024 16
ruby -Ilib benchmarks/retry_reads.rb profile 1024 1
```

Run each probe in a fresh process. For paired comparisons replace `-Ilib` with the other checkout's library path, keeping the probe fixed. Alternate which runs first for three pairs. Use the same arguments with `drain.rb measure` for uninstrumented timing. The [record](retry-reads-episode.json) includes raw rows and outcome digests. Check the [audit](../docs/issues/20261219224549_retry-read-cost-and-mixed-recovery.md) for limits and timing uncertainty.

Calibration separates nearest-rank p95 for reads, JSON parsing, JSON generation and file or directory sync. The timers cover calls across the queue inside the measured loop. Only the two checkpoint files contribute to the byte count. The sum of timed calls must fit within elapsed time. Setup, verification, other filesystem calls and probe overhead are outside the stage totals.

For these fixed-width inputs let `C` be the original counter file size in bytes, `L` the bytes per batch appended to the completion log and `k` the number of equal batches. The suffix stays shorter than `C` and there are at least two batches. Without reuse each acknowledgement reads the counter file and the previous suffix, or `k*C + L*k*(k-1)/2` bytes in total. With uninterrupted reuse both fresh and long-lived readers need `2*C + L*(k-1)` bytes at the first and final acknowledgement. These equations exclude log writes, queue metadata and pending chunks.

The optional `attempts_check` hint in `queue.json` binds the counter count, start offset, expected CRC and both files' identities, sizes and change times under the queue lock. The writer needs a later filesystem tick on the metadata temporary file. Coarse clocks may force full reads. Recovery validates the durable counter file and completion suffix without using the hint. Losing all reader caches and the hint requires no manual rebuild. The next eligible acknowledgement derives a new hint from those files. This detects accidental changes under the local queue locking and timestamp assumptions. It provides no authentication against an external writer.

The local gate checks every digest. For 256 paths it checks the fresh-store median against the exact sum, then applies the recorded allocation and read limits to the single-store median. For 512 and 1,024 paths it requires at least the two full checks and at most four checkpoint lengths. Each median uses three processes. Use a comparable local filesystem. Keep the existing write, timing and process memory checks separate.

## Alternating queue workers

Run from the checkout root. The [audit](../docs/issues/20261219230304_alternating-queue-workers.md) records the timing limitations. Keep the original [resource and memory observations](handoffs-episode.json) with each comparison.

```sh
ruby -Ilib benchmarks/handoffs.rb calibrate 64
ruby -Ilib benchmarks/handoffs.rb measure 256 4
ruby -Ilib benchmarks/handoffs.rb writes 256 4
ruby -Ilib benchmarks/handoffs.rb processes 256 4
ruby -Ilib benchmarks/handoffs.rb gate
ruby -Ilib benchmarks/handoffs.rb allocations
ruby -Ilib benchmarks/handoffs.rb resources
for workers in 2 4 8; do
  for size in 256 512 1024; do
    HANDOFF_WORKERS=$workers ruby -Ilib benchmarks/handoffs.rb gate "$size" 16
  done
done
```

The fixture uses the same fixed-width paths and final digest as the retry drain. A turn is one claim followed by its acknowledgement. Distinct stores take turns in a single process for timing and allocation measurements. The byte gate compares that schedule with separate forked workers taking the same turns. It does not measure concurrent lock contention. Every worker must exit successfully. Use equal batches and more batches than workers.

Expect `2*C` counter bytes and `L*(k-1)` completion bytes regardless of the number of alternating readers. The gate checks every digest and suffix total and the median counter bytes over three runs per mode. It assumes distinct filesystem change timestamps. In the [completion trials](completions-episode.json) `read_bytes` counts only counters and `suffix_bytes` counts log reads. The earlier handoff record uses the old reader algorithm.

Run `allocations` and `resources` with two stores and the recorded 256 paths in groups of four. The resource check includes peak process RSS for the full program with warmup. Its time limits remain provisional. Compare variants with at least three alternating pairs using the same probe and each checkout's library. The byte and allocation gates do not establish timing acceptance.

## Competing queue workers

```sh
ruby -Ilib benchmarks/queue_contention.rb calibrate
for workers in 1 2 4 8; do
  ruby -Ilib benchmarks/queue_contention.rb "$workers" "$((64/workers))" 4
done
for batch in 1 4 8 16; do
  ruby -Ilib benchmarks/queue_contention.rb 8 "$((32/batch))" "$batch"
done
```

Arguments are forked workers, turns per worker and paths per turn. Every turn claims a batch and acknowledges it. Start workers together after all have signalled readiness. Keep the 256 paths fixed. Repeat each setting five times, alternating checkout order for comparisons. The [contention audit](../docs/issues/20261219234044_queue-completion-reads-and-contention.md) records the results. The probe checks the ACK order against the completion log, occurrence conservation, empty counters and final status.

Durations are nanoseconds. Open covers entry to the lock file open through the start of flock. Wait covers exclusive flock. Hold ends just before closing the locked file. Sync measures individual fsync calls inside holds. Claim and ACK include waiting. Stage totals overlap. The wall interval includes dispatch, worker reporting and collection. Use the median of five run-level nearest-rank p95 values, and inspect maxima and the spread of cumulative waits between workers. The workload excludes time spent running the claimed tests. It cannot determine the best batch size for uneven tests.

## Completion fold memory

```sh
ruby -Ilib benchmarks/completion_fold.rb 2048 128
ruby -Ilib benchmarks/completion_fold.rb 2048 2048
ruby -Ilib benchmarks/completion_fold.rb gate
```

The second argument is the fixed path width in bytes. Setup reclaims all paths then acknowledges three equal batches. A fresh Ruby process acknowledges the last quarter. The parent verifies the entire outcome. Peak RSS from `/usr/bin/time` includes the child runtime and excludes parent setup and verification. CPU, wall time and allocations in that child cover the final acknowledgement. Use a comparable host. The gate checks all three outcome digests and compares median peak RSS with 1.15 times the maximum of the original three measurements for the selected implementation, rounded to bytes.

## Interrupted retry order

Run `ruby -Ilib benchmarks/retry_order.rb` in a separate process. The probe enumerates all 16 sequences of length four over two path names, all three nonempty splits between two workers and limits one through five. It interrupts reclaim after intent publication, increases the configured limit and reopens twice. All 240 outcomes must match the forward model under the original limit. Compare pending order, exact failure paths, workers and counts, saved counters and queue status. The [fault cases](../spec/polyrun/queue/mixed_retry_spec.rb) also test altered intents.

## Restarting a disposable guest

Use an isolated guest with a spare, disposable filesystem. Run the following in the guest for each of `chunks`, `lease`, `intent`, `completion`, `quarantine`, `reply`, `retry`, `reset`, `fold` and `handoff`. Use a fresh filesystem per point. After the serial line `CUT_HERE`, terminate the VM from the host without unmounting. Boot again on the same filesystem for `check`. Require `CHECK_OK`.

```sh
ruby -Ilib benchmarks/queue_restart.rb cut /disk/work "$point"
# After restart and remount
ruby -Ilib benchmarks/queue_restart.rb check /disk/work "$point"
```

The probe checks two consecutive reads before consuming outstanding work. Of 501 paths, `chunks` and `retry` must return all 501 in order. At `lease` the original worker holds all 501. At `intent`, `completion` and `reply` two are done and 499 remain leased. At `quarantine` two are done and the remaining 499 appear in the failure log. The retry cut happens after syncing the first returned chunk.

To automate both boots use `ruby -Ilib benchmarks/queue_restart_host.rb KERNEL INITRAMFS`. The host requires `qemu-system-aarch64`. It creates a private 128 MiB raw file per point with writeback caching, disables guest networking and stops only the spawned emulator. It fails on missing markers or a 60 second boot timeout. The kernel and initramfs are local prerequisites. Bundle Ruby, the queue files under `lib/polyrun/queue`, `lib/polyrun/error.rb` and the matching probe in the guest. The guest's `/start` must load virtio block and ext4 support and read `mode` and `point` from the kernel command line. In cut mode only, create ext4 on the blank virtual disk. Mount it at `/disk` in both modes. Run the corresponding probe with serial output. Emit `TEST_FAILED` and stop on setup errors. Never attach a host device or an existing data volume.

The [audit](../docs/issues/20261219163121_orphaned-commands-and-queue-endurance.md) records the environment and limits of this experiment. Host page cache survives these restarts. Include Ruby's zlib library in the guest. At `retry` the replacement worker reclaims all paths again and must see exactly 501 quarantine records with count two. At `reset` stop after syncing the second completion of a retried batch. At `fold` stop after publishing the next counter checkpoint during reclaim. After recovery and any remaining reclaim both must yield exactly two completions and 499 failures with count two. At `handoff`, two workers partially acknowledge separate retry leases. Stop after the second lease replacement and before the ledger append. Require two completed paths and two active leases on both reads, then 499 quarantined paths in reclaim order with exactly two attempts each.

## Mixed retry and worker loss

The [mixed episode](mixed-episode.json) records the starting source hashes, calibration, stress samples, 11 alternating trials and integrated checks. The [qualification data](qualification.json) records integrated source hashes, the separate resource checks, logical file bytes, command timings, independent histories and replay checks. Run these on a quiet host. The recorded resource limits apply to the measured MRI and host class.

```sh
ruby -Ilib benchmarks/mixed.rb calibrate 32
ruby -Ilib benchmarks/mixed.rb gate
ruby -Ilib benchmarks/mixed.rb resources
ruby -Ilib benchmarks/leases.rb resources
for size in 32 64 128 256 512; do ruby -Ilib benchmarks/mixed.rb bytes "$size" || exit 1; done
ruby -Ilib benchmarks/batch_loss.rb
ruby -Ilib benchmarks/mixed_history.rb
for version in 3.4.13 4.0.10; do RBENV_VERSION=$version ruby benchmarks/replay_processes.rb || exit 1; done
```

- Warm eight paths. For each pair, claim both paths, acknowledge one, reclaim the other, claim it again and acknowledge it. Check exact completion order, counters, leases and quarantine. The timed stages cover the first claim, partial ACK and reclaim. Wall and process CPU include the retry. The bytes probe counts logical reads and replacement writes in a separate process. It cannot infer physical disk traffic.
- Calibrate with distinct p95 values 19, 119 and 219. Use three baseline processes at 32 paths and five stress processes at 128. Start at the maximum stress sample times 1.15. Alternate three pairs per candidate against the last accepted implementation. Require the candidate median to meet every current ceiling and at most 99.9 percent of control allocations, rounded down. Check digests on both sides. Retain the tighter allocation limit on acceptance. Repeat five integrated samples. The ordinary gate checks digest and median allocations over three processes. The resource gate also checks time, lifetime RSS and storage. Process CPU is a proxy for energy. No network.
- The independent lease gate measures 2048 leases. Do not mix those claims with the 128-path probe.
- The batch loss probe rotates batch sizes 1, 4, 8 and 16 for five rounds over 32 paths. Each child command sleeps 12 ms for multiples of seven and 1 ms otherwise. Terminate the first worker immediately after a successful command and before ACK. Reclaim its lease and drain with two replacements. Verify that only the lost batch ran twice. Replay time covers the repeated command body. Total time includes process startup, loss, reclaim and drain. This sample cannot establish starvation bounds.
- History uses two records, each with five fresh processes for the same 128 paths, one warmup and 320 measured queue operations per process. Each sample has one iteration. Report the median and median absolute deviation across samples. Microseconds converted to nanoseconds retain microsecond precision. A one-iteration p95 is that sole measurement. No relative threshold or paired estimate follows from these records.
- Replay seed 42 serially and in reversed groups of four child processes. Compare reported results and observed inputs per index including confirmations. Test the one-second timeout with a three-second callback and check for late writes after the scheduled completion. The outer wall time includes launching the CLI. This is a qualification probe, not a parallel property runner.

## Recording pressure history

```sh
ruby -Ilib benchmarks/history.rb calibrate 32
ruby -Ilib benchmarks/history.rb measure 32
ruby -Ilib benchmarks/history.rb measure 128
ruby -Ilib benchmarks/history.rb gate
ruby -Ilib benchmarks/history.rb resources
```

The [episode](history-episode.json) measures construction and JSON export of an independent record with 101 samples, each containing two integer series. Raise only the observations per series. One warmup precedes three measured records per process. Calibration recovers 19 and 119 microseconds. The shared contract probe uses nearest rank for stage p95, the maximum of three in this case. Stored observation statistics follow the separate nearest-index convention in RFC 0020. Whole-loop CPU and elapsed times include checks and hashing. Storage is the size of one serialized record. The probe performs no network or history writes. RSS includes the process and fixtures.

Use the maximum of five stress samples times 1.15 for initial limits. Each trial targets at least one fewer allocation than its three-process control median while retaining any tighter limit. Alternate three fresh process pairs. Compare output digests and every median with the limits. Run at least ten trials before reviewing the integrated sample. The read-only gate checks allocations and the digest. Resources checks the remaining host-specific limits as well. See the [audit](../docs/issues/20261225094021_pressure-regression-checks.md) and the [CLI guide](../docs/QUALITY.md#pressure-comparisons).
