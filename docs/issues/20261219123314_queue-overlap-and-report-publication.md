# Check queue overlap and report publication

## Participants

Andrei Makarov (@amkisko)

## Decisions

Check actual invocation and reply intervals against legal serial executions. Separate the state of a command's external effects from the state of its lease. Require a complete set of CI inputs and preserve previous reports through write failures.

## Effects

### Initial investigation

1. High impact, needs a two-worker witness. A worker can lose its lease through parent recovery while other workers can still claim its paths. An interrupted worker can already have committed an external effect. Check the boundary between command completion and acknowledgement.
2. High impact, reproduced. The JUnit writer can replace its input with XML. It writes directly into the destination. Inject interrupted writes and exhaust storage in isolation. The CI job asks for every matching file even though the number of producers is known. A partial set can pass. The standalone RSpec adapter does not load its converter.
3. Medium impact, needs measurement. Merging canonical files validates, copies and counts rows multiple times. Measure allocations per validated merge and check the complete output before comparing costs.

### Worker recovery

`bundle exec rspec spec/polyrun/queue/worker_pool_spec.rb -e 'external effect'` recorded `a, a, b` for two input paths. Worker zero completed a real append and exited before acknowledgement. Worker one started claiming after the parent collected worker zero. The parent had already returned a to the queue. The original process result alone could not show the duplicate.

The parent now drains and waits for all its children before reclaiming their remaining leases. It still reports command results and worker failures separately. The test now records `a, b`, a failed overall result and a single path a available for recovery. `bundle exec rspec spec/polyrun/queue/worker_pool_spec.rb spec/polyrun/cli_run_queue_outcomes_spec.rb` passed 13 examples before the final extraction of the wait helper. The larger checks below include the extraction.

The delay costs one worker label per failed worker until collection finishes. A stuck sibling delays recovery. No new path or process identifier goes through the pipe. A lease is local state. External effects can outlive a worker. Explicit requeue, diagnostic reruns, manual recovery and a second independent consumer can still repeat effects. Use idempotent commands or reconcile at the destination before retrying.

### Complete call histories

The [checker](../../spec/support/queue_history.rb) starts with two distinct paths on two leases held by one worker label. Each invocation and reply has a monotonic timestamp. If call A finishes before call B starts, A must precede B. At each step select a remaining call starting no later than the earliest remaining reply. Compare its reply with the independent sequential rule, then recurse with the updated state. Accept if at least one complete order fits. Search is factorial in the worst case, bounded here to nine calls per history.

The [cases](../../spec/polyrun/queue/linearizability_spec.rb) exercise claim, empty claim, heartbeat, acknowledgement, reclaim and status across separate store handles and threads. The first wave omits acknowledgement in half of the cases to force recovery. The next wave tries the stale lease and finishes the other lease. A final observation checks completion counts and active identities. Synthetic controls reject impossible precedence, double consumption and reused identities. These are complete single-path calls with at most one reclaim, no elapsed lease expiry and no quarantine. Separate process tests cover interruptions. Repetition varies schedules but cannot prove all possible histories.

- `bundle exec rspec spec/polyrun/queue/linearizability_spec.rb` passed both examples.
- `for seed in {1..15}; do bundle exec rspec spec/polyrun/queue/{linearizability,worker_pool}_spec.rb --seed "$seed" -e 'external effect' -e 'overlapping claims' || exit 1; done > tmp/next2/repeat.log 2>&1` passed 15 runs with 180 histories and 15 interrupted commands. The seeds vary example order. Scheduling still depends on the OS.

### Report publication

- `bundle exec rspec spec/polyrun/reporting/junit_publication_spec.rb > tmp/next2/pub-red.log 2>&1` initially failed four of five examples. A child limited to 64 bytes per file replaced the old report with a prefix. A source could become its own output. A missing output directory caused an uncaught filesystem error. The standalone adapter raised a missing constant error.
- `bundle exec rspec spec/polyrun/reporting/junit_publication_spec.rb -e 'producer list' -e 'producer file' -e 'publication stops' > tmp/next2/pub-red2.log 2>&1` exposed two more errors. Zero inputs produced an empty suite and a missing producer raised an uncaught exception. A deliberate child exit before rename left the previous report intact. `bundle exec rspec spec/polyrun/reporting/junit_publication_spec.rb` passed all eight after correction.
- The writer renders first, writes a temporary file beside the destination, preserves existing permission bits and closes the file before rename. Input aliases and nonregular outputs are rejected. The adapter fixes both absolute destinations at installation. Normal write failures clean up the temporary file. Abrupt termination may leave a temporary file containing test details. Replacement changes the inode. Extended attributes, hard-link identity and persistence through power loss are outside the guarantee. The file-size limit tests partial writes without filling the disk.
- The coverage job names every expected producer using the worker count. A failed conversion prevents the test results upload. The following local check ran the actual workflow command with stub-free RSpec producers. With worker 2 missing and an extra worker 9 it returned 2 and preserved the old file. Adding worker 2 gave exit 0 and five cases. No hosted job or upload ran.

```sh
bundle exec ruby -ryaml -rfileutils -rtmpdir -ropen3 -e '
job = YAML.load_file(".github/workflows/test.yml").dig("jobs","coverage")
script = job.fetch("steps").find { |step| step["id"]=="junit" }.fetch("run")
env = job.fetch("env")
lib = File.expand_path("lib")
Dir.mktmpdir do |dir|
  FileUtils.mkdir_p("#{dir}/spec/support")
  FileUtils.mkdir_p("#{dir}/coverage")
  FileUtils.cp("spec/support/junit_formatter.rb","#{dir}/spec/support/")
  Dir.chdir(dir) do
    report = "coverage/junit-coverage.xml"
    File.write(report,"previous")
    File.write("spec/run_spec.rb",%q{require_relative "support/junit_formatter"
RSpec.describe("producer") { it("works") { expect(2 + 2).to eq(4) } }})
    [0,1,3,4,9,2].each do |i|
      log, status = Open3.capture2e({"CI"=>"1","POLYRUN_SHARD_INDEX"=>i.to_s},RbConfig.ruby,"-I",lib,"-S","rspec","spec/run_spec.rb")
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

### Publication pressure

The [local binding](../../benchmarks/binding.md#publishing-merged-reports) and [raw episode](../../benchmarks/publication-episode.json) cover four canonical inputs, three formats and three passes per process. Calibration separated synthetic stage p95 values of 19, 119 and 219 microseconds. The 512-case baseline used three processes. The initial and final 2,048-case samples used five each. The revision is the working tree's parent. The source digests distinguish the uncommitted Ruby trees. Each trial alternated three control and three candidate processes. Allocation was the primary measure. Retain a change only below the tighter of the previous allocation limit and 99.9% of the paired control median, with the same digest and all other medians within the original limits.

- Five of eleven changes passed. Reuse rows with normalized floating point times, avoid unnecessary failure hash copies, skip HTML copies for plain fields, remove the extra copy for line breaks and append Markdown cells directly. Six trials missed the required reduction or a secondary limit and were rolled back. The last four missed the allocation goal. Stop without relaxing the limit.
- Median allocations went from 370,080 to 262,482 per process. Peak process RSS went from 32,784,384 to 31,145,984 bytes. The median wall times were 68,158 and 68,381 microseconds. CPU times were 68,090 and 68,288 microseconds. There is no measured speed improvement. Final file storage stayed at 885,570 bytes. No network transfer or energy measurement. This comparison starts after correcting publication.
- The temporary driver ran `python3 tmp/next2/run.py start`, `python3 tmp/next2/candidates.py` and `python3 tmp/next2/run.py finish`. The first gate invocation exposed a private method call in the harness. A public entry point corrected it. Repeat the checks with `ruby -Ilib benchmarks/publication.rb gate > tmp/next2/gate.json && ruby -Ilib benchmarks/junit.rb gate > tmp/next2/junit.json` and `ruby -Ilib benchmarks/publication.rb resources > tmp/next2/resources.json && ruby -Ilib benchmarks/junit.rb resources > tmp/next2/junit-resources.json`. Both passed after creating `tmp/next2`. Resource checks needed host access for the macOS counters. Publication used 262,482 allocations against 280,702. The earlier in-memory conversion gate measured 175,480 against 391,867.

Independent XML and CSV parsing matched all 2,048 source rows.

```sh
mkdir -p tmp/next2/check
ruby -Ilib -r ./benchmarks/publication -e 'root="tmp/next2/check"; PublicationPressure.publish(PublicationPressure.fixture(root,2048),root,2048)'
python3 - <<'PY'
import json,csv,xml.etree.ElementTree as ET
root='tmp/next2/check/'
source=[r for i in range(4) for r in json.load(open(root+'part-%d.json'%i))['testcases']]
suite=ET.parse(root+'report.xml').find("testsuite")
rows=list(csv.DictReader(open(root+'report.csv',newline='')))
assert len(source)==len(suite)==len(rows)==2048
for case,xml,row in zip(source,suite,rows):
    tag=xml[0].tag if len(xml) else "passed"
    assert case["status"]==dict(failure="failed", skipped="pending").get(tag,tag)
    assert row["status"]==("skipped" if case["status"]=="pending" else case["status"])
    for key in ("classname","name"): assert case[key]==row[key]==xml.get(key)
    if "failure" in case:
        assert case["failure"]["message"]==xml[0].get("message")==row["failure_message"]
        assert case["failure"]["body"]==xml[0].text
print(len(source),"matched")
PY
```

### Verification

- `bundle exec rspec spec/polyrun/queue spec/polyrun/cli_run_queue_outcomes_spec.rb spec/polyrun/reporting spec/polyrun/export spec/polyrun/cli_report_commands_spec.rb --format json --out tmp/next2/focus.json` passed 136 examples. `mkdir -p tmp/next2/ruby34 && cp -R lib spec benchmarks bin polyrun.yml .rspec tmp/next2/ruby34/ && cd tmp/next2/ruby34 && RBENV_VERSION=3.4.13 POLYRUN_COVERAGE=1 POLYRUN_COVERAGE_BRANCHES=1 ruby -S rspec spec/polyrun/queue/{linearizability,worker_pool}_spec.rb spec/polyrun/reporting/junit_publication_spec.rb` passed 14 examples with coverage on Ruby 3.4.
- `bundle exec rspec --format json --out tmp/next2/full.json > tmp/next2/full.log 2>&1` reported 1,098 examples, zero failures, nine pending and zero suite errors. `bundle exec polyrun report-junit -i tmp/next2/full.json -o tmp/next2/full.xml && xmllint --noout tmp/next2/full.xml` passed. Independent XML parsing confirmed all 1,098 cases and nine skips.
- `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/next2/optional.json > tmp/next2/optional.log 2>&1 && ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format progress` passed 14 native and performance examples and two SQL examples. These runs exercised all nine opt-in cases.
- `bundle exec polyrun --suite outcomes mutate > tmp/next2/outcomes.log 2>&1 && bundle exec polyrun --suite contracts mutate > tmp/next2/contracts.log 2>&1` detected all eight outcome and 22 contract mutations with passing baselines and failing RSpec examples. This is the existing selection, not mutation coverage of every new branch.
- `bundle exec rubocop --cache false --format simple > tmp/next2/lint.log && bundle exec rbs -I sig validate` passed with 442 files and no offenses. `ruby -e 'abort unless File.readlines("spec/spec_paths.txt",chomp:true) == Dir["spec/**/*_spec.rb"].sort'` and `git diff --check` exited 0.
- `/usr/bin/time -p ruby usr/bin/release.rb --build-only --output tmp/next2/artifacts && wc -c tmp/next2/artifacts/*.gem` built the Ruby gem at 206,848 bytes and the Java gem at 203,776 bytes. One local wall observation of 0.70 seconds for the pair. Earlier packages predate these changes. No publication.
- Checked terminal results and generated files for success, partial input, empty suites and write errors. No interactive UI, remote service call, new dependency or learned model in these changes. Markdown layout on a narrow display and external CI viewers remain untested.

## Next

- The [subsequent audit](20261219161736_active-leases-and-durable-reports.md) covers active commands during reclaim, fresh report directories and storage errors before and after publication.

## Source

- [Worker and report outcomes](20261219120158_worker-and-report-outcomes.md)
- [Bounded history proposal](20261219114347_mathematical-checks-for-batches-and-forecasts.md)
- [Engineering change record](../changelogs/20261219124042_interrupted-workers-and-report-publication.md)
