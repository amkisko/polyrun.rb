# Queue deadlines, scheduling loss and timing evidence

## Participants

Andrei Makarov (@amkisko)

## Decisions

Check the queue against a bounded state model and test actual process exits separately. Compare the planner with an independent exhaustive assignment search on small inputs. Score forecasts against held-out durations. Preserve the existing strategies and timing fields. Keep machine-specific performance limits separate from the deterministic examples.

## Effects

### Regressions found

- High impact, reproduced. A claim or heartbeat at 0.875 seconds into a second lost the fraction. Reclaim at age 0.375 seconds succeeded with a 0.5 second threshold. Persist nine fractional digits on both writes. Old timestamps remain readable. Clock jumps across processes remain outside this check.
- High impact, reproduced. A zero-run fragment with a duration of 80 changed a measured weight of 2 to 80 and could trigger variance warnings. It also contributed an unobserved file to the default weight calculation. Preserve event totals and distinguish missing measurements from measured zeros.
- Reproduced on extreme finite input. The weighted mean of two maximum finite floats and one half-maximum became infinite before division. Use rational arithmetic only on overflow. A negative run count also passed through the CLI and could replace the prior report. Reject malformed, negative and fractional counts.
- `bundle exec rspec spec/polyrun/queue/lease_deadline_spec.rb spec/polyrun/timing/stats_spec.rb --format progress` failed four of six cases, then passed all six. `bundle exec rspec spec/polyrun/timing/merge_spec.rb` failed on three known keys instead of two. `bundle exec rspec spec/polyrun/timing spec/polyrun/queue/lease_deadline_spec.rb` passed 27 cases after the loader fix.
- `bundle exec rspec spec/polyrun/cli_queue_timing_reports_spec.rb spec/polyrun/timing/stats_spec.rb` failed two of 17 cases before count validation and passed all 17 afterwards. The CLI regression now lives in `spec/polyrun/timing/merge_spec.rb`.

### Queue model and process boundaries

- `bundle exec rspec spec/polyrun/queue/state_space_spec.rb` passed both graphs. Distinct paths reached 60 states and 160 edges. Equal paths reached 25 states and 58 edges. Maximum shortest prefix lengths were six and five. Each edge checks persisted work, owners, retries, terminal records, two reopens and completion. Progress assumes surviving workers make successful acknowledgements. This covers one representative prefix per abstract state and enabled action. It does not enumerate every history, time change, file corruption or process schedule.
- As a negative control, reverse the pending prefix in a disposable copy. The first failing trace was claim a, then reclaim. The next batch contained b then a. The input with equal paths still passed.
- `bundle exec rspec spec/polyrun/queue/process_recovery_spec.rb` passed five cases. `for seed in {1..20}; do bundle exec rspec spec/polyrun/queue/process_recovery_spec.rb --seed "$seed" --format progress || exit 1; done` passed all 20 runs. Check a 501-path claim before and after lease publication, a partial acknowledgement and a mixed retry and quarantine after intent and lease publication, and competing acknowledgement and reclaim. Exiting a child process exercises OS lock release and replay. Power loss and network filesystems need independent evidence.

```sh
mkdir -p tmp/next/fault && cp -R lib spec .rspec tmp/next/fault/ && cd tmp/next/fault && ruby -pi -e 'sub("paths + read_chunk(head)", "read_chunk(head) + paths")' lib/polyrun/queue/file_store_pending.rb && ruby -S rspec spec/polyrun/queue/state_space_spec.rb --format progress > ../fault.log 2>&1
```

### Scheduling and statistics

- `ruby -Ilib benchmarks/scheduling.rb` and `ruby -Ilib benchmarks/scheduling.rb --ordered` completed. Use the [ordered domain and metrics](../../benchmarks/binding.md) to reproduce the following 3,125 vectors per worker count. These bounds apply only to the declared inputs.
- Two workers. LPT achieved 2,765 optima and a worst ratio of 7/6. The witness [2,2,2,3,3] has peak 7 against 6. Stable placement reached 13/10, HRW 12/7 and pinned LPT 7/6 against its own feasible optimum. The pins alone could raise the optimum by 3/2. Rotating predictions reached 9/5.
- Three workers. LPT and pinned LPT attained all respective optima. Stable placement reached 5/4. Both HRW and rotated predictions reached 13/5. Pins could double the minimum possible peak. HRW also serves the distinct goal of limiting remapping.
- The nearest-rank example constructs two different 20-observation inputs with the same reported fields. Appending the same twenty ones produces pooled p95 values 3 and 4. Both merged records retain 7. A pooled percentile needs more information. A chronological last value requires ordering information.
- `ruby -Ilib benchmarks/scheduling.rb --replay tmp/contracts/final.json tmp/contracts/final.json` recovered zero file error and identical peaks at all worker counts. A synthetic change of durations in the replay spec gives a five-second training estimate, eight seconds on replay and five seconds for hindsight LPT.

### Held-out replay

`bundle exec rspec --format json --out tmp/next/holdout.json` ran 1,054 examples with zero failures and nine pending. `ruby -Ilib benchmarks/scheduling.rb --replay tmp/next/full.json tmp/next/holdout.json` matched all 179 files containing passed examples in both runs. Mean absolute file error was 0.931 seconds. The second run included one extra replay example. Suite duration rose from 148.098 to 309.336 seconds. Neither host load nor test order was controlled. These observations cannot establish the cause of the slowdown.

The three numbers for each worker count are the training prediction, the peak obtained by applying the training assignment to held-out durations, and the peak after replanning with held-out durations. All values are seconds.

- Two workers gave 73.752, 155.900 and 154.242.
- Three workers gave 49.168, 112.005 and 102.828.
- Five workers gave 29.501, 76.482 and 61.697.

The five-worker difference of 14.785 seconds compares two assignments on the same durations. It is an estimate from sequential measurements. Actual concurrent wall times and the global optimum for 179 files remain unknown.

### Timing pressure

- Calibrate with `ruby -Ilib benchmarks/timing.rb calibrate 512`. Synthetic stage p95 values were 19, 119 and 219 microseconds. The [raw episode](../../benchmarks/timing-episode.json) records the direct comparison, input sizes, times, source fingerprints, limits and all 12 paired trials. Use the [binding](../../benchmarks/binding.md) for executable measurements. The original local driver ran `python3 tmp/next/run.py start`, `python3 tmp/next/trials.py`, `python3 tmp/next/more.py`, `python3 tmp/next/cache.py` and `python3 tmp/next/run.py finish`. Temporary drivers are not required to run the probes or gates.
- The starting revision includes the initial correctness fixes. Use five stress and five final samples at 2,048 paths per fragment. Across three measured repetitions, median allocations fell from 1,246,386 to 134,334 objects. Median aggregate wall time changed from 180,694 to 62,506 microseconds and CPU from 179,838 to 60,099 microseconds. Median peak process RSS changed from 27,623,424 to 26,689,536 bytes. Both series used 470,311 fixture bytes and the same result digest. No network traffic.
- Eight trials passed. The first two failed sibling limits. Both passed on retest after caching directory resolution. Direct JSON file loading and in-place ranking failed the tighter allocation limit. Keep only the passing changes. The final run includes count validation. Stop here because the remaining repeated work includes validation and output generation and the declared budgets pass. No claim about asymptotic complexity.
- `ruby -Ilib benchmarks/timing.rb gate` and `ruby -Ilib benchmarks/timing.rb resources` passed with a median of 134,334 objects against 158,751. `ruby -Ilib benchmarks/contracts.rb gate` and `ruby -Ilib benchmarks/contracts.rb resources` passed with 261,399 objects. The local sandbox denied the OS time utility access to the clock rate. Both resource runs used the approved host counters.

### Validation

- `bundle exec polyrun --suite contracts validate` passed. `bundle exec polyrun --suite contracts mutate` initially detected 20 of 22 mutations. Add a mismatched worker at the deadline and reverse the overflow inputs. The final clean baseline passed 47 examples. All 22 changes across seven methods produced RSpec failures. The result check below found no missing or spurious detections in the recorded run.
- `bundle exec rspec --format json --out tmp/next/full.json` ran 1,053 examples with zero failures and nine pending before the additional held-out replay example. `bundle exec rspec spec/polyrun/partition/scheduling_spec.rb -e 'replays the training' --format progress` passed that example.
- `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/next/optional.json` passed all 14 cases. `ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format progress` passed both SQL checks. Together they exercised all nine pending examples.
- `mkdir -p tmp/next/ruby34 && cp -R lib spec benchmarks polyrun.yml .rspec tmp/next/ruby34/ && cd tmp/next/ruby34 && RBENV_VERSION=3.4.13 ruby -S rspec spec/polyrun/queue/{lease_deadline,process_recovery,state_space}_spec.rb spec/polyrun/timing/stats_spec.rb spec/polyrun/partition/{scheduling,timing_keys}_spec.rb --format progress` passed 28 examples on Ruby 3.4.13 in isolation before the replay example was added.
- `bundle exec rubocop --cache false --format simple` passed on 433 files. `bundle exec rbs -I sig validate` and `git diff --check` exited successfully. `ruby -e 'abort unless File.readlines("spec/spec_paths.txt",chomp:true) == Dir["spec/**/*_spec.rb"].sort'` matched all 181 spec paths.
- `/usr/bin/time -p ruby usr/bin/release.rb --build-only --output tmp/next/artifacts` built the Ruby gem at 204,288 bytes and the Java gem at 201,216 bytes. One local wall observation of 2.38 seconds for the pair. Previously prepared packages predate these changes. No publication.

```sh
ruby -rjson -e 'd=JSON.parse(File.read("tmp/mutation-contracts.json"));p d.slice("ok","mutations","killed","survived");p d["baseline"]["code"];p d["results"].reject{|r| r["code"]=="KILLED" && r["stdout"].match?(/\d+ examples, [1-9]\d* failures?/)}.map{|r|r.values_at("code","line","subject")}'
```

### Scope

The queue is local to cooperating workers with access to one lock and storage directory. Recovery uses its durable files after process state is lost. The directory lookup cache lasts one load and rebuilds from the filesystem. The measurements use synthetic paths. Replay reads local test reports and emits aggregate counts and durations. Keep raw reports local. No browser, account, remote service, learned model or new dependency is involved. The README explains missing values and the interpretation of reported statistics. No new interactive surface.

## Next

Collect repeated comparable training and holdout runs before changing the default cost estimator. Prioritize improvements by measured excess peak load and check the effect on placement stability. Validate crash durability separately if power loss or a shared filesystem becomes a requirement.

## Source

- [Contract plan](../plans/20261219102146_executable-mathematical-contracts.md)
- [Earlier checks](20261219102146_branch-coverage-and-partition-checks.md)
- [Engineering draft](../changelogs/20261219112705_queue-deadlines-and-timing-inputs.md)
