# Preserve command failures through isolation and CI reporting

## Participants

Andrei Makarov (@amkisko)

## Decisions

Follow the signal from an invocation through the worker, parent and report. Check the original batch separately from path recovery. Count one result per primary command. Isolation is diagnostic work. A failed batch must make the run fail even when all isolated tests pass.

## Effects

### Read-only findings before remediation

1. High impact, reproduced. The [ordered pair](20261219114347_mathematical-checks-for-batches-and-forecasts.md) still gives a successful CLI status after a failed RSpec batch. With batch size one, two successful batches appear as one. The parent counts worker exits, waits for any child and lacks a separate record of batch results. Check unrelated child ownership, abrupt exits, empty workers, invalid modes and recovery under load.
2. High impact, needs a producer test. The JUnit merger discards per-shard summaries and accepts missing example arrays as empty. A passing example alone cannot establish that the producer completed successfully. Check single and merged inputs, mixed formats, invalid rows, missing globs and report preservation.
3. Medium impact, needs measurement. JUnit rendering normalizes string keys repeatedly, builds per-row arrays, scans statuses several times and escapes every field. Measure allocations per full conversion. Check XML, CSV and Markdown independently. Retain the same answers across paired trials.

### Worker results

The worker now reports one byte per primary command before acknowledging or isolating it. A worker stops on the original failure. A failed singleton stays unacknowledged. When isolation succeeds for a whole batch, the paths are done but the run fails. For a clean run with n paths and batch size b, the control is `ok = ceil(n / b)`, `fail = 0`, `done = n`, `leases = pending = 0`. Success also requires all worker exits to succeed.

The parent drains the pipes while workers run and waits for each owned PID. The event stream carries no path or identifier. Queue files still contain paths and worker labels. One interrupted command without a result contributes no count. A recovery exception is raised after collecting the remaining workers. Checking a zero pending count now costs a directory lookup so a surviving chunk cannot masquerade as an empty queue.

- `bundle exec rspec spec/polyrun/cli_run_queue_outcomes_spec.rb` failed all eight original examples. `bundle exec rspec spec/polyrun/queue/worker_loop_spec.rb` failed two of eight. Replaying `bundle exec ruby tmp/math-research/pair.rb` from the linked investigation now gives exit 1 and one failed batch in both modes. The size-one control gives exit 0 and two successful batches.
- `bundle exec rspec spec/polyrun/cli_run_queue_outcomes_spec.rb spec/polyrun/queue/file_store_isolation_spec.rb -e 'pending work disappears' -e 'empty claim'` failed twice before the zero-count check and passed both after it.
- `bundle exec rspec spec/polyrun/queue/worker_pool_spec.rb` exposed cleanup stopping on the first recovery error. All three examples now pass, including the 33-path control with worker counts 1, 3 and 8 crossed with batch sizes 1, 4, 32 and 34. Separate CLI checks cover an unrelated child, a worker killed during its second command and a misspelled failure mode.

### Report integrity

For each input let E be the number of cases and U the recorded number of errors outside examples. Each report contributes `E + (U > 0 ? 1 : 0)` rows. The added row retains U in its message. RSpec provides no corresponding per-error example identities. Compare totals across both input orders and retain individual error and failure tags. Conversion success concerns report generation. Explicit messages and traces may still contain private data. Keep reports local unless reviewed. The fallback for a missing exception no longer dumps arbitrary metadata.

- `bundle exec rspec spec/polyrun/reporting/junit_outcomes_spec.rb` failed all seven initial examples. After the first fix, two Ruby hash calls broke because the optional argument consumed keywords. Restoring positional calls resolved both. Later regressions covered mixed keys, an ambiguous double schema, loading the formatter alone, invalid and overflowing durations, and unrelated producer fields. All 14 final examples passed. The deliberately overflowing numeric string also produces a Ruby range warning.
- `bundle exec rspec spec/polyrun/cli_run_queue_outcomes_spec.rb spec/polyrun/queue/worker_loop_spec.rb spec/polyrun/cli_run_queue_spec.rb spec/polyrun/cli_run_queue_validation_spec.rb spec/polyrun/queue/{worker_pool,file_store_isolation}_spec.rb spec/polyrun/reporting spec/polyrun/cli_report_commands_spec.rb spec/polyrun/cli_queue_timing_reports_spec.rb` passed 76 examples. `mkdir -p tmp/dec19/ruby34 && cp -R lib spec benchmarks bin polyrun.yml .rspec tmp/dec19/ruby34/ && cd tmp/dec19/ruby34 && RBENV_VERSION=3.4.13 ruby -S rspec spec/polyrun/queue/worker_loop_spec.rb spec/polyrun/reporting/junit_outcomes_spec.rb` passed 22 examples without loading a Ruby 4 native binary.
- `bundle exec polyrun --suite outcomes validate` passed. `bundle exec polyrun --suite outcomes mutate` initially caught seven of eight changes. Negating the error check survived because the report could hide unwanted failure data on a passing row. Checking the parsed cases caught that change. All eight final mutations and all 22 from `bundle exec polyrun --suite contracts mutate` had a passing baseline and failed RSpec examples. These counts apply to the selected operators and methods only.

### Pressure measurements

Use the [binding](../../benchmarks/binding.md#junit-conversion) and [raw measurements](../../benchmarks/junit-episode.json). The starting point includes the first correctness fixes. It is a working tree, identified by the digest of the Ruby sources under `lib`, with the revision as its parent. The calibration and three 512-example samples preceded five 2,048-example stress samples. Each of 13 trials alternated three fresh control and candidate processes per side. All met their paired allocation limits, existing resource limits and output digest. The final five samples include the subsequent input checks. Changes concentrated on string allocation, escaping, status counting and row construction. Further reductions would require revisiting formatting or the output representation. Stop here while the same answers fit the budget.

- Median allocated objects per three conversions fell from 1,013,881 to 217,063. Wall time went from 77,487 to 53,235 microseconds and CPU time from 77,334 to 52,919 microseconds. Process peak RSS went from 28,868,608 to 27,099,136 bytes. Output stayed at 586,861 bytes per conversion with the same digest. These are local observations with synthetic inputs. No energy measurement or production speed estimate.
- The temporary trial driver used `python3 tmp/dec19/run.py start`, `python3 tmp/dec19/trials.py`, `python3 tmp/dec19/more.py`, `python3 tmp/dec19/finish.py` and `python3 tmp/dec19/run.py finish`. Use the checked-in Ruby commands to repeat the final checks. `ruby -Ilib benchmarks/junit.rb gate` and `ruby -Ilib benchmarks/junit.rb resources` passed. The latter needed host access for the macOS counters. Both measured 217,063 allocations against 391,867.

### Independent output check

The following check passed for all 2,049 rows. It parses the exported values independently of the Ruby renderer.

```sh
mkdir -p tmp/dec19
ruby -Ilib -r ./benchmarks/junit -e 'j=Polyrun::Reporting::Junit;d=j.parse_input(JSON.parse(JunitPressure.fixture(2048)));d["hostname"]="runner";%w[xml csv markdown].each{|format| File.write("tmp/dec19/report.#{format}",j.render(d,format:format))}' && xmllint --noout tmp/dec19/report.xml && python3 - <<'PY'
import csv, collections, xml.etree.ElementTree as ET
suite=ET.parse("tmp/dec19/report.xml").find("testsuite")
rows=list(csv.DictReader(open("tmp/dec19/report.csv", newline="")))
assert len(rows)==len(suite)==int(suite.get("tests"))==2049
assert [int(suite.get(k)) for k in ("failures","errors","skipped")]==[512,1,512]
assert collections.Counter(r["status"] for r in rows)==dict(passed=1024,failed=512,skipped=512,error=1)
for case,row in zip(suite,rows):
    tag=case[0].tag if len(case) else "passed"
    assert row["name"]==case.get("name") and row["classname"]==case.get("classname")
    assert row["status"]==("failed" if tag=="failure" else tag)
    if tag in ("error","failure"): assert row["failure_message"]==case[0].get("message")
print(len(rows),"rows OK")
PY
```

### Verification

The last full run included all production changes. `bundle exec rspec --format json --out tmp/dec19/final.json > tmp/dec19/final.log 2>&1` reported 1,086 examples, zero failures, nine pending and zero suite errors. This check preserved 1,086 cases and nine skips.

```sh
bundle exec polyrun report-junit -i tmp/dec19/final.json -o tmp/dec19/final.xml && xmllint --noout tmp/dec19/final.xml && python3 -c 'import json,xml.etree.ElementTree as ET; d=json.load(open("tmp/dec19/final.json")); s=ET.parse("tmp/dec19/final.xml").find("testsuite"); assert len(s)==int(s.get("tests"))==d["summary"]["example_count"]; assert len(s.findall("testcase/skipped"))==int(s.get("skipped"))==d["summary"]["pending_count"]; print(len(s),s.get("skipped"))'
```

After that run, coverage identified an untested startup error. Added one example simulating `EAGAIN` on the second fork. The first worker runs a real failing command. The parent collects its exit, returns both paths for the next claim and raises the startup error. No product change was needed. Reran the three pool examples and the following focused coverage check. All 34 passed. Only lines 32, 33, 34 and 36 in the child block of the pool had zero hits across these three source files. The parent coverage fragment cannot see those child hits. The command counts and crash scenarios independently exercise the child.

```sh
(mkdir -p tmp/dec19/covered && cp -R lib spec benchmarks bin polyrun.yml .rspec tmp/dec19/covered/ && cd tmp/dec19/covered && POLYRUN_COVERAGE=1 POLYRUN_COVERAGE_BRANCHES=1 ruby -S rspec spec/polyrun/queue/worker_pool_spec.rb spec/polyrun/queue/worker_loop_spec.rb spec/polyrun/cli_run_queue_outcomes_spec.rb spec/polyrun/reporting/junit_outcomes_spec.rb)
ruby -rjson -e 'JSON.parse(File.read("tmp/dec19/covered/coverage/polyrun-coverage.json"))["coverage"].each{|file,rows|next unless file.match?(/worker_pool|junit_input|worker_loop/);p [File.basename(file),rows["lines"].each_index.select{|i|rows["lines"][i]==0}.map(&:succ)]}'
```

- `for seed in 7 11 19 29 43; do bundle exec rspec spec/polyrun/queue/worker_pool_spec.rb spec/polyrun/cli_run_queue_outcomes_spec.rb --seed "$seed" -e 'worker death' -e 'other worker' -e 'unrelated child' || exit 1; done` passed all 15 executions. These vary example order and leave child scheduling to the OS.
- `bundle exec rspec --format json --out tmp/dec19/full.json > tmp/dec19/full.log 2>&1` reported 1,082 examples, zero failures and nine pending before the final cases. `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/dec19/optional.json > tmp/dec19/optional.log 2>&1` passed 14 examples with zero pending. `ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format progress` passed both SQL examples. These separate runs cover the nine opt-in examples.
- `bundle exec rubocop --cache false --format simple > tmp/dec19/lint.log` checked 439 files with no offenses. `bundle exec rubocop --cache false --format simple spec/polyrun/queue/worker_pool_spec.rb` passed after adding the worker matrix. `bundle exec rbs -I sig validate`, `ruby -ryaml -e 'YAML.load_file(".github/workflows/test.yml")'`, `ruby -e 'abort unless File.readlines("spec/spec_paths.txt",chomp:true) == Dir["spec/**/*_spec.rb"].sort'` and `git diff --check` exited 0.
- `/usr/bin/time -p ruby usr/bin/release.rb --build-only --output tmp/dec19/artifacts && wc -c tmp/dec19/artifacts/*.gem` built the Ruby gem at 205,824 bytes and the Java gem at 202,752 bytes. One local wall observation of 0.42 seconds for the pair. Both contained the worker pool and JUnit input reader. Earlier staging files predate this change. No publication.
- The operator surfaces are terminal status and generated reports. Checked success, failure and empty input handling, numeric totals and recovery messages. The XML and CSV checks exercise machine consumption. Narrow-screen Markdown layout and downstream CI viewer behavior remain unverified. No interactive UI, remote service, learned model or new dependency is involved.

## Next

- See the [subsequent audit](20261219123314_queue-overlap-and-report-publication.md) for interrupted command effects, expected CI producers and publication faults. External effects after a manual retry and physical storage failures remain separate concerns.

## Source

- [Worker loop](../../lib/polyrun/queue/worker_loop.rb)
- [Parent collector](../../lib/polyrun/cli/run_queue_command.rb)
- [JUnit conversion](../../lib/polyrun/reporting/junit.rb)
- [Worker pool](../../lib/polyrun/queue/worker_pool.rb)
- [Engineering change record](../changelogs/20261219121635_worker-and-report-outcomes.md)
