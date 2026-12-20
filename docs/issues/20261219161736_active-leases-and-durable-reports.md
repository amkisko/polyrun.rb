# Protect active commands and isolate report generations

## Participants

Andrei Makarov (@amkisko)

## Decisions

Check lease ownership, active execution and elapsed time independently. Keep CI producers and their consumer in the same fresh directory. Inject storage failures into temporary workspaces and verify observable state after reopening.

## Effects

### Initial investigation

1. High impact. The worker updates its heartbeat only before each blocking command. A separate consumer may return a live lease to pending before acknowledgement. Check the primary and isolated commands, an idle lease on the same worker, and abrupt worker exit.
2. High impact. The queue syncs the intent payload but has no directory barrier before mutating files. It can remove the intent without syncing logs or replacement state. Reports close before rename but have no sync boundary. Exercise failed file and directory syncs and replay before making durability claims.
3. Medium impact. CI knows the expected names but a reused workspace can contain all five names from the previous invocation. Test with an old complete generation and a new incomplete one.
4. Measurement target. The detailed status and expiry scan parse every lease timestamp, format durations and read the complete snapshot under lock. Check the same results at two loads before optimizing.

### Active leases

The [worker](../../lib/polyrun/queue/worker_loop.rb) now validates ownership and takes a nonblocking [execution lock](../../lib/polyrun/queue/file_store_execution.rb) while holding the queue lock. It releases the queue lock before running any command. The per-lease lock spans primary execution, isolated commands and acknowledgement. Other consumers can work on idle leases. A competing reclaim can see a stale lock file after worker exit. Acquiring its lock establishes that the process no longer holds it.

- `bundle exec rspec spec/polyrun/queue/active_lease_spec.rb > tmp/next3/active-red.log 2>&1` failed all three initial checks. The command itself opened the queue in another process with an elapsed threshold of zero. It recovered one path during a singleton and both paths during the first isolated command. This tests an expired deadline without a sleep. `bundle exec rspec spec/polyrun/queue/active_lease_spec.rb spec/polyrun/queue/{worker_loop,worker_pool,lease_deadline}_spec.rb spec/polyrun/cli_run_queue_outcomes_spec.rb > tmp/next3/active-check.log 2>&1` passed 26 examples after the fix.
- `bundle exec rspec spec/polyrun/queue/lease_deadline_spec.rb > tmp/next3/deadline-red.log 2>&1` failed two of four cases. A scan spanning a deadline reclaimed only one of two equally old leases. An unparseable heartbeat was treated as expired. Now each scan samples one time after obtaining the queue lock. ISO timestamps with or without fractional seconds are readable. Invalid timestamps give unknown age in status and stop age-based recovery before any selected lease is changed. `bundle exec rspec spec/polyrun/queue/lease_deadline_spec.rb spec/polyrun/queue/file_store_spec.rb` passed 17 examples.
- The lock covers the lifetime of the managed worker. The external command can survive that worker. A stuck worker with an open lock also prevents recovery by worker ID. Stop it and reconcile external effects before retrying. This assumes cooperating consumers using the same updated code and local filesystem. Manual claims have no implicit execution lock.

### Storage faults

`bundle exec rspec spec/polyrun/queue/storage_fault_spec.rb > tmp/next3/sync-red.log 2>&1` failed all five initial cases. After adding syncs, both 501-path claim interruptions restored the input order. Partial acknowledgements survived an error syncing the completion log or ledger, including a non-ASCII path. A failed heartbeat file sync left the previous timestamp in place. Additional tests cover a quarantine log error, duplicate execution and a stale claim. `bundle exec rspec spec/polyrun/queue/active_lease_spec.rb spec/polyrun/queue/storage_fault_spec.rb` passed all ten.

Queue replacements now sync the file before rename and the directory afterwards. Removing pending chunks requires a directory sync before publishing the lease. The queue syncs log appends before clearing the intent and syncs the directory after removal. Replay first retries the directory sync. A failed operation may still commit during recovery. Reopen with `queue status --json` before deciding what to retry. These tests inject I/O errors at operating system boundaries. They do not simulate device write caches, media loss or a real power cut.

The write comparison used five independent temporary queues in one Ruby process. Median elapsed time for 32 claim, heartbeat and acknowledgement sequences changed from 63,930 to 66,234 microseconds after the sync changes. The samples before were 63,144, 61,685, 79,612, 63,930 and 73,471. After they were 67,986, 66,234, 67,675, 64,432 and 65,489. This isolated comparison precedes the lease scan trials. It has no throughput guarantee.

```sh
ruby -Ilib -rpolyrun -rtmpdir -e '
clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond) }
5.times do
  Dir.mktmpdir do |dir|
    store = Polyrun::Queue::FileStore.new(dir)
    store.init!(Array.new(32) { |i| "case-#{i}" })
    before = clock.call
    32.times do
      id = store.claim!(worker_id: "one", batch_size: 1).fetch("lease_id")
      store.heartbeat!(worker_id: "one", lease_id: id)
      store.ack!(worker_id: "one", lease_id: id)
    end
    elapsed = clock.call - before
    abort unless store.status == {"pending"=>0,"leases"=>0,"done"=>32}
    puts elapsed
  end
end'
```

### Report generation

`bundle exec rspec spec/polyrun/reporting/junit_publication_spec.rb -e 'CI producers' -e 'sync' > tmp/next3/report-red.log 2>&1` failed all three new cases. After correcting the producer directory and sync boundaries, `bundle exec rspec spec/polyrun/reporting/junit_publication_spec.rb > tmp/next3/report-check.log 2>&1` passed all 11. The report writer preserves the old file on a failed data sync. If the directory sync fails after replacement, the CLI reports the replacement and returns an error. Consume a report only on successful conversion.

The coverage job creates a fresh temporary directory for the RSpec producer set. The test helper still defaults to the checkout temporary directory outside that job. No new identifier appears in exported report data. The runner must protect temporary files because RSpec details can contain private traces. The following local probe ran both workflow shell commands. Two different directories were allocated. An old complete set, a previous worker 2 and a new worker 9 could not replace missing worker 2. Conversion returned 2 and preserved the previous output. After the current worker 2 finished, conversion returned 0 and exactly five rows. No hosted job or upload ran.

```sh
bundle exec ruby -ryaml -rfileutils -rtmpdir -ropen3 -e '
job = YAML.load_file(".github/workflows/test.yml").dig("jobs","coverage")
script = job.fetch("steps").find { |step| step["id"]=="junit" }.fetch("run")
setup = job.fetch("steps").find { |step| step["id"]=="report_directory" }.fetch("run")
env = job.fetch("env")
lib = File.expand_path("lib")
Dir.mktmpdir do |dir|
  FileUtils.mkdir_p("#{dir}/spec/support")
  FileUtils.mkdir_p("#{dir}/coverage")
  FileUtils.cp("spec/support/junit_formatter.rb","#{dir}/spec/support/")
  Dir.chdir(dir) do
    FileUtils.mkdir_p("tmp")
    5.times { |i| File.write("tmp/rspec-#{i}.json", %q{{"examples":[]}}) }
    generations = Array.new(2) do
      File.write("env","")
      log, status = Open3.capture2e({"RUNNER_TEMP"=>dir,"GITHUB_ENV"=>"env"},"bash","-eo","pipefail","-c",setup)
      abort log unless status.success?
      File.read("env").strip.split("=",2).last
    end
    abort if generations.uniq.length != 2
    File.write(File.join(generations.first,"rspec-2.json"),%q{{"examples":[]}})
    env["POLYRUN_RSPEC_REPORT_DIR"]=generations.last
    report = "coverage/junit-coverage.xml"
    File.write(report,"previous")
    File.write("spec/run_spec.rb",%q{require_relative "support/junit_formatter"
RSpec.describe("producer") { it("works") { expect(2 + 2).to eq(4) } }})
    [0,1,3,4,9,2].each do |i|
      log, status = Open3.capture2e(env.merge("CI"=>"1","POLYRUN_SHARD_INDEX"=>i.to_s),RbConfig.ruby,"-I",lib,"-S","rspec","spec/run_spec.rb")
      abort log unless status.success?
      next unless [9,2].include?(i)
      log, status = Open3.capture2e(env,"bash","-eo","pipefail","-c",script)
      bytes = File.read(report)
      p [i, status.exitstatus,bytes.scan("<testcase ").size]
      abort log unless i==9 ? status.exitstatus==2 && bytes=="previous" : status.success? && bytes.scan("<testcase ").size==5
    end
  end
end'
```

### Lease pressure

Use the [binding](../../benchmarks/binding.md#lease-scans-and-recovery) and [raw episode](../../benchmarks/leases-episode.json). Calibration gave distinct synthetic stage values of 19, 119 and 219 microseconds. The baseline uses three 512-lease processes. Stress and final integration use five 2,048-lease processes each. The revision is the parent of the working tree. Source digests distinguish the uncommitted Ruby trees. The synthetic workload starts after the correctness changes.

- The first eleven trials alternated three control and candidate processes per side. Three passed. The first independent resource check failed the replacement claim limit at 1,972 microseconds against 1,855. The episode retains those measurements. The twelfth trial used five processes per side. It freezes unchanged lease values during reclaim and copies only the outer index before deleting entries. That change met the allocation limit and every time limit. No limit was raised. A separate final resource check measured the claim at 1,420 microseconds.
- Four changes remained. The scan lists directory entries once under lock to avoid opening nonexistent guards. Each commit uses one ledger timestamp. Status and reclaim parse immutable values. The detailed status result can contain frozen strings. The lock list costs memory proportional to queue directory entries. The eight other trials missed allocation or time limits. Trial eleven checked an already numeric batch size before integer conversion. Its proposed string conversion saving was unsubstantiated.
- Initial and final integrated process medians were 245,562 and 126,197 allocations, 80,186 and 51,820 microseconds wall time, 79,291 and 42,583 microseconds CPU, and 35,651,584 and 33,177,600 bytes peak RSS. File storage stayed at 1,679,656 bytes. The stable result digest matched. Median stage p95 for reclaim went from 22,872 to 16,352 microseconds. Status went from 3,422 to 3,573 and replacement claim from 1,188 to 1,763. The aggregate improvement does not imply a faster individual claim. No network or energy measurements.
- The temporary trial driver used `python3 tmp/next3/run.py start`, `python3 tmp/next3/candidates.py`, `python3 tmp/next3/reduce.py` and `python3 tmp/next3/run.py finish`. The maintained commands are `ruby -Ilib benchmarks/leases.rb gate > tmp/next3/gate.json && ruby -Ilib benchmarks/publication.rb gate > tmp/next3/publication.json` and `ruby -Ilib benchmarks/leases.rb resources > tmp/next3/final-resources.json && ruby -Ilib benchmarks/publication.rb resources > tmp/next3/publication-resources.json` after creating `tmp/next3`. Both allocation and resource gates passed. The macOS resource probes needed host access for the clock counters. Final publication used 262,518 objects against 280,702. Lease recovery used 126,197 against 148,575.

### Verification

- `bundle exec rspec spec/polyrun/queue spec/polyrun/cli_run_queue_outcomes_spec.rb spec/polyrun/reporting spec/polyrun/export spec/polyrun/cli_report_commands_spec.rb --format json --out tmp/next3/focus.json` passed 151 examples. `mkdir -p tmp/next3/ruby34 && cp -R lib spec benchmarks bin polyrun.yml .rspec tmp/next3/ruby34/ && cd tmp/next3/ruby34 && RBENV_VERSION=3.4.13 POLYRUN_COVERAGE=1 POLYRUN_COVERAGE_BRANCHES=1 ruby -S rspec spec/polyrun/queue/{active_lease,lease_deadline,storage_fault,worker_pool}_spec.rb spec/polyrun/reporting/junit_publication_spec.rb` passed 29 examples on Ruby 3.4 with coverage.
- `for seed in {1..10}; do bundle exec rspec spec/polyrun/queue/{active_lease,storage_fault,lease_deadline}_spec.rb --seed "$seed" || exit 1; done > tmp/next3/repeat.log 2>&1` passed 140 executions across ten example orders.
- `bundle exec rspec --format json --out tmp/next3/full.json > tmp/next3/full.log 2>&1` reported 1,113 examples, zero failures, nine pending and zero suite errors. `bundle exec polyrun report-junit -i tmp/next3/full.json -o tmp/next3/full.xml && xmllint --noout tmp/next3/full.xml` passed. Independent XML parsing confirmed all 1,113 cases and nine skips.
- `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/next3/optional.json > tmp/next3/optional.log 2>&1 && ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format progress` passed 14 performance and native examples and two SQL examples, including all nine opt-in cases.
- `bundle exec polyrun --suite outcomes mutate > tmp/next3/outcomes.log 2>&1 && bundle exec polyrun --suite contracts mutate > tmp/next3/contracts.log 2>&1` detected eight outcome mutations and 22 contract mutations with successful baselines and failing RSpec examples. The outcome suite now follows the requeue condition into the worker loop.
- `bundle exec rubocop --cache false --format simple > tmp/next3/lint.log && bundle exec rbs -I sig validate` passed with 446 files and no offenses. `git diff --check` and `ruby -e 'abort unless File.readlines("spec/spec_paths.txt",chomp:true) == Dir["spec/**/*_spec.rb"].sort'` passed.
- `/usr/bin/time -p ruby usr/bin/release.rb --build-only --output tmp/next3/artifacts && wc -c tmp/next3/artifacts/*.gem` built the Ruby gem at 207,872 bytes and the Java gem at 204,800 bytes. One local wall observation of 0.39 seconds for the pair. Both contained the new execution and publication files. Earlier staging files predate the change. No publication.
- Reviewed terminal exit results and generated reports under normal, missing-input and failed-write conditions. No interactive UI, hosted service change, learned model or new dependency. Hosted CI presentation and narrow displays remain unverified.

## Next

- Follow [surviving commands and storage restart](20261219163121_orphaned-commands-and-queue-endurance.md) for the next experiments and remaining limits.

## Source

- [Earlier overlap and publication audit](20261219123314_queue-overlap-and-report-publication.md)
- [Engineering change record](../changelogs/20261219162731_active-leases-and-report-freshness.md)
