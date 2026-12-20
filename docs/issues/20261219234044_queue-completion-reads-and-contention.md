# Completion reads and queue contention

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep the exclusive queue lock, publication order, fsyncs, counter semantics and completion log. Measure the same ordered drain through independent stores, separate processes and fresh readers. Use generated paths and disposable storage. Keep host and lease identities out of reports. No service, product screen, authentication, user data or network transfer is involved. CPU time is the energy proxy.

## Effects

### Ranked audit candidates before remediation

1. High impact, needs validation. An interrupted partial ACK can have matching ledger and done rows while its remaining lease has different occurrences. In FileStore.valid_commit? compare the intended lease change with the current lease before replay. Test both sides of publication and retries from another worker.
2. Medium impact, high confidence. Each writer change in FileStore.read_path_attempts scans the growing suffix. A fresh reader also reloads the full counter file. Measure logical bytes separately. Compare against one final fold plus initial verification. Try an optional hint tied to both files, the start and the checksum, published with existing queue metadata. Refuse same-size edits even with restored mtime. A lost hint must recover from the counter snapshot and completion log. Do not rely on clock resolution without a later filesystem tick.
3. Medium impact, needs validation. Separate FileStore.with_lock wait time from lock occupancy, file synchronization and wall time under real process competition. Compare distributions and exact outcomes with ordered handoffs. Do not trade durability for latency.

### Correctness findings

- Confirmed, high impact. `bundle exec rspec spec/polyrun/queue/mixed_retry_spec.rb` failed 6 of 10 examples before the change. Restoring a completed path to a partially acknowledged lease or removing another held lease was accepted after interruptions at intent, metadata or lease replacement. Both can change work ownership. Recovery now checks the exact remaining occurrences and untouched leases against the pre-publication record. If leases already match, require the corresponding metadata and completion length. Replaying a fully published lease does not reconstruct the lost preimage. This assumes trusted local queue storage.
- `bundle exec rspec spec/polyrun/queue/checkpoint_reads_spec.rb` exposed two errors in the first shared hint. Adding 2^64 to the offset could pass a fixed-width field comparison. An oversized checksum raised RangeError rather than a queue error. Reject values outside the file offset or CRC range. Corruption tests also cover same-length overwrite with restored mtime, replacement, a coarse tick, missing hint and restart.
- `bundle exec rspec spec/polyrun/queue/storage_fault_spec.rb` failed one case. A failure at the third root directory sync opened three separate handles. The new implementation uses one handle per locked operation, closes on error, opens a new one for recovery and still performs all four recovery syncs. No change to pending-directory syncs.
- `bundle exec rspec spec/polyrun/queue/{mixed_retry,process_recovery,storage_fault,retry_drain,file_store_recovery,checkpoint_reads}_spec.rb` passed 61 examples. `for seed in {1..10}; do bundle exec rspec spec/polyrun/queue/{mixed_retry,checkpoint_reads,storage_fault,process_recovery}_spec.rb --seed "$seed" || exit 1; done > tmp/next10/repeat.log 2>&1` passed 36 examples on each of ten seeds. `mkdir -p tmp/next10/ruby34 && cp -R lib spec benchmarks bin polyrun.yml .rspec tmp/next10/ruby34/ && cd tmp/next10/ruby34 && RBENV_VERSION=3.4.13 POLYRUN_COVERAGE=1 POLYRUN_COVERAGE_BRANCHES=1 ruby -S rspec spec/polyrun/queue/{mixed_retry,checkpoint_reads,file_store_recovery,retry_drain,retry_accounting,state_space,history_contract,process_recovery,storage_fault}_spec.rb spec/polyrun/reporting/junit_publication_spec.rb` passed 108 examples on MRI 3.4.13.
- `ruby -Ilib benchmarks/retry_order.rb` checked 240 finite retry orders. The [guest procedure](../../benchmarks/binding.md#restarting-a-disposable-guest) used `ruby -Ilib benchmarks/queue_restart_host.rb tmp/next10/vm/kernel tmp/next10/vm/guest` with the current queue files. All ten interruptions produced CUT_HERE and CHECK_OK. The handoff left exactly two acknowledged and 499 still held. After replay and reclaim all 499 reached the second attempt in the expected order. The host page cache survived. These tests do not establish power loss safety.

### Read and write costs

- Local MRI 4.0.10 on arm64 macOS. The [binding](../../benchmarks/binding.md#retry-checkpoint-reads) gives the assumptions, equations and maintained commands. `ruby -Ilib benchmarks/handoffs.rb gate` failed on the old suffix total. `ruby -Ilib benchmarks/retry_reads.rb gate` failed with 570688 bytes in all three cold runs against 17834. The initial prototype met the read target but `ruby -Ilib benchmarks/handoffs.rb allocations` failed at 11046 against 10660.
- Both read commands and the allocation gate passed after correction. For 256 paths in batches of four, the two-store medians changed from 18435 to 12290 counter bytes and 177408 to 5544 completion bytes. Fresh readers and alternating workers now both read 17834 bytes. These counts exclude queue metadata. Replacing intent, metadata and counter files grew from 263807 to 270188 bytes under alternating workers. No lookup is shared after a changed file stamp or on replay. The full fold, frequent reclaims and coarse clocks can still require large reads.
- `for workers in 2 4 8; do for size in 256 512 1024; do HANDOFF_WORKERS=$workers ruby -Ilib benchmarks/handoffs.rb gate "$size" 16 || exit 1; done; done > tmp/next10/matrix.jsonl` checked 54 runs across workers and sizes including 27 forked runs. At 1024 paths and batch 16 the completion reads were 22176 bytes, previously 709632. `ruby -Ilib benchmarks/drain.rb growth` passed with medians of 254460 and 506822 replacement bytes at 512 and 1024 paths.
- The [episode](../../benchmarks/completions-episode.json) records the source digests, calibration, three baseline processes at 64 paths, five stress processes at 256, thirteen paired trials and five integration samples. Temporary drivers used `python3 tmp/next10/run.py start unused 1 suffix_bytes`, `python3 tmp/next10/run.py cycle 'Share verified completion identity across locked queue users' 0.04 suffix_bytes`, `python3 -u tmp/next10/ladder.py`, `python3 -u tmp/next10/continue.py`, `python3 tmp/next10/run.py cycle 'Reuse the queue directory descriptor only while holding its exclusive lock' 0.99 cpu_us` and `python3 tmp/next10/run.py finish`. A temporary candidate passed JSON options positionally and failed before measurement. Restore the control, use keyword arguments and exclude that attempt from the trial count.
- Four of thirteen trials met all trial limits. Keep the shared hint, frozen replacement name, single acquisition of change times per stamp and per-operation root directory descriptor. Keep the recovery fixes independently of these timing results. The [ordered probe](../../benchmarks/binding.md#alternating-queue-workers) calibrated at 19 and 119 microseconds. Use 1.15 times the maximum stress sample as an initial ceiling. Tighten the primary to at most the control median times the recorded ratio. Each trial alternates three pairs with the same digest. The final median was 9639 allocations, 124482 CPU microseconds, 133452 wall microseconds, 25640960 bytes process peak RSS and 44640 bytes final storage. No physical I/O or electricity measurement.

### Concurrency and latency

- `ruby -Ilib benchmarks/queue_contention.rb calibrate` separated open, wait, hold, sync, claim and ACK at 19, 119, 219, 319, 419 and 519 synthetic nanoseconds. The direct sample verified nested timers. The [procedure](../../benchmarks/binding.md#competing-queue-workers) uses separate processes with a start barrier and fixed turns. The episode retains five samples for each group. The front of the queue, the order in the completion log and the outstanding leases are different observations. Every completed run checked the completion multiset, ACK order, empty counters and final status.
- With batches of four, median wait p95 was 2, 1415, 4618 and 10841 microseconds for one, two, four and eight processes. Eight processes previously waited 11541 microseconds at p95. The final hold p95 was 1722 microseconds for eight processes. Opening the lock file and individual syncs reached 61 and 55 microseconds. Each operation has several syncs. The median of maximum waits was 12267 microseconds. These are sample summaries, without a significance or fairness guarantee.
- With eight workers, batches of 1, 4, 8 and 16 consumed 577902, 151638, 78121 and 42988 microseconds wall time for the same 256 paths. The corresponding wait p95 values were 9772, 10917, 10445 and 10494 microseconds. Larger batches reduce acquisitions. They may also leave more work held by an interrupted worker. Keep the default unchanged until uneven test durations and retry costs are included.

### Resource checks and timing limits

- The macOS sandbox denied the clock information required by the process RSS meter. Run `for probe in handoffs drain retries backlog leases; do ruby -Ilib "benchmarks/$probe.rb" resources > "tmp/next10/final-$probe-resources.json" || echo "$probe failed"; done` with that permission. Four passed. The 2048-lease replacement claim measured 1872 microseconds against 1855. `ruby -Ilib benchmarks/completion_fold.rb gate` passed with a median peak of 46530560 bytes against 55639245.
- Before descriptor reuse the first single-reader drain exceeded 123906 CPU microseconds at 132775. The final gate passed at 118981. Seven separate alternating pairs of `ruby -Ilib benchmarks/drain.rb measure` and `ruby -Itmp/next10/before/lib benchmarks/drain.rb measure` gave respective CPU medians 124022 and 130306. Timing acceptance remains host dependent.
- Seven pairs for `ruby -Ilib benchmarks/leases.rb measure` gave 2092 microseconds after and 2186 before. With the full test suite finished, nine rotating runs gave 1663 after and 1644 before. A separate prototype decoding mutable paths for a whole-queue claim measured 1506 but increased allocations and only won five of nine paired claims. Leave it out. `ruby -Ilib benchmarks/leases.rb resources >tmp/next10/idle-resources.json` then passed at 1721. Preserve the earlier miss and the existing ceiling. No consistent claim latency improvement is established.

### Checkout validation

- `bundle exec rspec --format json --out tmp/next10/full.json > tmp/next10/full.log 2>&1` produced 1198 examples, no failures or outside errors and 9 pending. `bundle exec polyrun report-junit -i tmp/next10/full.json -o tmp/next10/full.xml` and `xmllint --noout tmp/next10/full.xml` succeeded. The checked XML had 1198 test cases and 9 skips.
- `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/next10/optional.json > tmp/next10/optional.log 2>&1 && ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format progress` passed 14 performance and native examples and 2 SQL examples, including all pending groups.
- `bundle exec polyrun --suite contracts mutate`, `bundle exec polyrun --suite outcomes mutate` and `bundle exec polyrun --suite properties mutate` detected 32, 8 and 6 edits respectively. All baselines passed. The two RSpec runs had failing examples on every edit. The property run confirmed the expected assertion for each edit.
- `bundle exec rubocop --cache false --format simple` passed 470 files. `bundle exec rbs -I sig validate`, `git diff --check` and the sorted spec path comparison passed.
- `/usr/bin/time -p ruby usr/bin/release.rb --build-only --output tmp/next10/artifacts` completed in 0.37 seconds. `wc -c tmp/next10/artifacts/*.gem` gave 222720 Ruby and 219648 Java bytes. Both packages passed `Gem::Package#verify`. No release or remote CI run.

## Next

- Repeated reclaims still rewrite and read the full remaining counter snapshot. Evaluate a bounded representation only with recovery, duplicate and corruption controls. Keep the 2048-lease gate separate.
- Repeat worker-loss measurements on representative test commands before changing any batch default. The synthetic schedules cannot establish starvation bounds.

## Source

- [Engineering change](../changelogs/20261219235101_reuse-verified-completions-across-workers.md)
- [Checkpoint and contention measurements](../../benchmarks/completions-episode.json)

- [Earlier handoff experiments](20261219230304_alternating-queue-workers.md)
- [Interrupted retry order](20261219224549_retry-read-cost-and-mixed-recovery.md)

## Follow-up audit

Medium impact, high confidence, missing measurement. Reclaim reads the counter snapshot and folds deferred completions under the queue lock. The completion log and counter snapshot are authoritative. Rebuild any discarded process cache or checkpoint hint by verifying both. Measure repeated counter decoding, copies, serialization, log writes, lease reads, chunk scanning and path copying on alternating small acknowledgements and reclaims. Preserve syncs, intent recovery and exact order. Separately measure uneven test work and actual replay following worker loss. Keep the existing lease ceiling separate.

### Follow-up measurements

See the [protocol and commands](../../benchmarks/binding.md#mixed-retry-and-worker-loss), [alternating trials](../../benchmarks/mixed-episode.json) and [raw qualification records](../../benchmarks/qualification.json).

- Mixed load, supported. Every pair of paths forces a reclaim between small ACKs. Logical counter reads were 13833, 52265, 202857, 798953 and 3170793 bytes at 32, 64, 128, 256 and 512 paths. This series shows near-quadratic growth over the measured range. The earlier linear completion result applies to uninterrupted drains only.
- Allocation reduction, supported. At 128 paths the starting median was 25646 objects. Four of eleven alternating trials satisfied the full budget. Keep the directory lookup without temporary key-value arrays, the one-path counter, single-chunk prepend and direct concatenation of reverse reclaims. The integrated median was 24752. The new 24854-object gate failed on the control and passed on the checkout. The directory syncs and recovery protocol remain in place.
- Independent resource gates, supported. At 2048 leases median claim time was 1485 microseconds against the existing 1855 limit. At 128 mixed paths median stage p95 times for claim, partial ACK and reclaim were 1097, 901 and 1394 microseconds. Both resource checks passed. The sandbox denied the OS time utility access to resource counters. Repeating the checks with resource access produced the recorded samples.
- Batch qualification, limited to synthetic commands. For sizes 1, 4, 8 and 16 the median total times were 311067, 160356, 145252 and 155668 microseconds. Repeated work cost 15853, 19438, 38294 and 65459 microseconds respectively. The shortest observed median was at eight. Smaller batches repeated fewer paths. No default change.
- `for probe in retries drain handoffs backlog leases mixed; do ruby -Ilib "benchmarks/$probe.rb" gate; done` passed all six checks. `BUNDLE_FROZEN=true bundle exec rspec spec/polyrun/queue` passed 149 examples. The [quality follow-up](20261219231513_quality-contracts-and-replay.md#follow-up-audit) records the later checks.
