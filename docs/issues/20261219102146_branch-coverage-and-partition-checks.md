# Branch coverage and partition checks

## Participants

Andrei Makarov (@amkisko)

## Decisions

Check public results against independent predictions on the working tree based on `85f0375`, including the pending partition changes. The initial investigation used MRI 4.0.10 and synthetic inputs. The subsequent implementation pass added failing examples before correcting the observed behavior.

## Effects

### Branch counts disappear or the merge fails

High impact for branch-enabled runs, high confidence, reproduced. Two workers loaded the same file. One took the true branch and one took the false branch. A control process executed both calls. For this method, the control branch counts equal the componentwise sum of the two worker counts. Compare only the branches inside the method. Loading the file twice executes its definition twice.

With `POLYRUN_COVERAGE_BRANCHES=1`, the collector wrote nested maps. The workers recorded `(1, 0)` and `(0, 1)`. The control recorded `(1, 1)`. The native merger raised `TypeError: branches must be an Array`. The Ruby merger silently returned `[]`. The existing merge examples use arrays of branch records. Agreement on those inputs cannot establish that the merger accepts the collector's output.

Save this probe as `tmp/math-check-Aw8Snx/repro.rb` in a fresh directory or substitute a new temporary directory throughout. Run from the checkout with branch collection available and coverage disable flags unset.

```ruby
require "polyrun"
require "tmpdir"

Dir.mktmpdir do |dir|
  root = File.realpath(dir)
  Dir.mkdir("#{root}/lib")
  file = "#{root}/lib/sample.rb"
  File.write(file, "def choose(x)\n  x ? 1 : 0\nend\n")
  worker = <<~RUBY
    Polyrun::Coverage::Collector.start!(root: ARGV[0], output_path: ARGV[1])
    require ARGV[2]
    ARGV.drop(3).each { |value| choose(value == "yes") }
  RUBY
  paths = [%w[yes], %w[no], %w[yes no]].map.with_index do |values, index|
    path = "#{root}/#{index}.json"
    system({"POLYRUN_COVERAGE_BRANCHES" => "1"}, RbConfig.ruby, "-Ilib", "-rpolyrun",
      "-e", worker, root, path, file, *values, exception: true)
    path
  end
  merge = Polyrun::Coverage::Merge
  p native: merge.native_acceleration?
  inputs = paths.map { |path| merge.parse_file(path) }
  inputs.each { |input| p input.fetch(file).fetch("branches") }
  p ruby: merge.merge_two_ruby(*inputs.take(2)).fetch(file).fetch("branches")
  p combined: merge.merge_files(paths.take(2)).fetch(file).fetch("branches")
end
```

- `ruby -Ilib tmp/math-check-Aw8Snx/repro.rb` printed `native: true`, the three branch maps and `ruby: []`, then exited 1 with the type error.
- `cp -R lib tmp/math-check-Aw8Snx/lib` copied the Ruby sources without the extension. The copy alone still loaded a native extension. `ruby --disable-gems -Itmp/math-check-Aw8Snx/lib tmp/math-check-Aw8Snx/repro.rb` printed `native: false` and `combined: []`. The parent selects the merger. The children still collect from the checkout.

### What does a shard weight mean?

Medium potential impact on load distribution. High confidence about the direction, unresolved intent. Increasing a positive weight lowers that shard's score in `Hrw.weighted_shard_for`, which maximizes `score / weight`. With fixed inputs a shard can lose paths as its weight rises. This contradicts a capacity interpretation and fits a penalty interpretation. Existing examples require that placement can change without specifying which shard should gain work.

```ruby
require "polyrun/partition/plan"
ENV.delete("POLYRUN_HRW_FAST_SCORE")
items = Array.new(10_000) { |i| "spec/file_#{i}_spec.rb" }
[1, 2, 10].each do |weight|
  plan = Polyrun::Partition::Plan.new(items: items, total_shards: 2,
    strategy: "weighted_hrw", shard_weights: [weight, 1], seed: "polyrun-hrw")
  abort unless (plan.shard(0) + plan.shard(1)).tally == items.tally
  p [weight, plan.shard(0).size, plan.shard(1).size, plan.shard(0).include?(items.first)]
end
```

`ruby -Ilib tmp/math-check-Aw8Snx/weights.rb` ran the block above. Shard zero received 5011, 2492 and 542 paths respectively. The first path moved from shard zero to shard one at weight 10 compared with weight 1. All three plans preserved every occurrence. The counts describe this fixture only.

### Control for greedy placement

`ruby -Ilib tmp/math-check-Aw8Snx/lpt.rb` matched all 9801 plans against a linear scan. The temporary driver enumerated every ordered list of length 0 through 4 over `a,b,c`, every assignment of costs 0, 1 or 2 to the three names and 1 through 3 shards. For each `cost_binpack` plan without constraints, it sorted by descending cost then ascending path and recomputed each bucket sum before choosing the least loaded bucket, breaking ties by index. It compared ordered manifest paths and their combined tally. This checks a finite domain and makes no optimality claim.

`bundle exec rspec spec/polyrun/coverage/collector_spec.rb spec/polyrun/coverage/merge_spec.rb spec/polyrun/coverage/merge_native_spec.rb spec/polyrun/partition/plan_spec.rb spec/polyrun/partition/hrw_spec.rb --format progress` passed 95 examples with zero failures. The drivers were local experiments. The branch and weight probes above preserve the inputs for a future regression test.

### Implementation audit scope

The implementation pass starts from the same uncommitted partition and queue changes. Preserve existing HRW placements for ordinary weights. Treat a larger positive divisor as a penalty. A capacity-based strategy would require a separate compatibility decision.

Ranked candidates before editing the product:

1. Reproduce the branch loss with real worker fragments. Check sparse and repeated decisions, mixed representations and both engines.
2. Compare committed queue states with occurrence counts through stale acknowledgements, retry limits and interruption. Check conflicting or incomplete recovery records before applying any effects.
3. Check greedy assignment, saved placement and HRW against independent oracles. Exercise numeric limits and ties. Check timing sums against exact arithmetic.
4. Measure allocations per fixed workload. Investigate repeated HRW mode reads, score conversions, digest construction, interpolation and weight normalization. Check coverage map copies, serialization of nested keys and line arrays, and repeated indexing on fragment merges. Keep only changes with equivalent answers and measured benefit.

### Regression results

- High impact on branch-enabled coverage, observed with high confidence. `bundle exec rspec spec/polyrun/coverage/branch_contract_spec.rb --format progress` failed five of seven examples before repair. After `make native-extension`, `bundle exec rspec spec/polyrun/coverage --format progress` passed with two optional installation checks pending. The final contract checks include two decisions on one line, three real workers, all six orders, both groupings, disjoint arms, a large integer sum and refusal of ambiguous mixtures of maps and arrays. The representation on disk did not change.
- High impact on hard placement, observed with high confidence. `bundle exec rspec spec/polyrun/partition/placement_contract_spec.rb --format progress` failed three of seven cases. A leading `./` on either the input or the rule could bypass a hard pin. Very small uniform weights placed all 32 example paths on shard zero after division overflowed. This numerical case has low expected frequency. The fix uses exact division on overflow. `bundle exec rspec spec/polyrun/partition --format progress` passed 120 examples at that point. A subsequent check compares both scoring modes with independent assignment calculations. The bounded scan covers all 9801 cases above.
- High impact on interrupted queue recovery, observed with high confidence. `bundle exec rspec spec/polyrun/queue/file_store_recovery_spec.rb:44 --format progress` failed on an unexpected completion file after a ledger conflict, before subsequent edits moved the example. Replay now verifies the ledger first. `bundle exec rspec spec/polyrun/queue/history_contract_spec.rb --format progress` failed three cases for missing completion or failure rows and substituted work, then three cases for malformed failure data and invalid retry counts. Reconcile the multiset of released paths with the returned prefix plus quarantine records before replay. Validate retry counts on read. `bundle exec rspec spec/polyrun/queue --format progress` passed all 64 cases after the final change.
- The history model enumerates both workers and both commands over two steps, then drains the queue. It compares ownership, path counts, reclaim records, completed paths, failures and the initial tally. The cases include duplicate paths, refused operations and reopening. The pre-publication interruption uses 501 paths. The tests assume working local file locks. They do not prove power-loss safety, exactly-once commands, full validation of arbitrary queue corruption or correctness across all schedules.
- Timing checks compare grouped results with a rational mean and exact event totals. The implementation uses the maximum of reported p95 values. The test makes no claim that this equals the percentile of pooled observations.

### Mutation assessment

The [commands and measurement contract](../../benchmarks/binding.md) are retained for reruns. The control deliberately selects earlier examples in the same areas. It does not represent every earlier test.

- `bundle exec polyrun --suite contracts mutate --output tmp/contracts/control-mutations.json -- bundle exec rspec spec/polyrun/coverage/merge_spec.rb spec/polyrun/partition/plan_spec.rb spec/polyrun/partition/hrw_spec.rb spec/polyrun/queue/file_store_spec.rb spec/polyrun/timing/merge_spec.rb` exited 1 with 3 detected and 12 surviving changes.
- `bundle exec polyrun --suite contracts mutate` initially could not select the coverage subject because the default source filter excludes directories named `coverage`. The suite now includes library coverage sources. The first run detected 14 of 15 changes. Decrementing the recorded reclaim attempt survived. The model now checks each lease's recorded worker, paths and attempt. The final run detected all 15. Both final baselines passed. The two reports contained identical mutation IDs, and each detection included an RSpec failure. These numbers concern the selected arithmetic and comparison operators only.

### Pressure results

[Raw samples and ceilings](../../benchmarks/contracts-episode.json) cover the corrected code before optimization and the integrated code. The earlier broken merge could not complete this workload. The calibration at 256 paths recovered 19, 119 and 219 microseconds. The direct sample separated stage values from total wall and CPU time. The checkout-local driver ran `python3 tmp/contracts/run.py start`, `python3 tmp/contracts/run.py cycle NAME RATIO` for the recorded hypotheses and ratios, and `python3 tmp/contracts/run.py finish`. It used OS wait4 for peak RSS. The retained Ruby commands use the OS time utility for the same process-lifetime measurement. No physical energy, remote load, soak or storage throughput was measured.

Eleven trials targeted allocated objects at 1024 paths. Each compared three alternated pairs of fresh processes, with the same output digest. Keep trials 3, 4, 5, 7, 8 and 11. Reject 1, 2 and 6 on serialization time, 9 on multiple timing limits and 10 on allocations. An exceeded time limit does not identify a cause. No ceilings were raised. Stop after the five-process integrated check passed. Further reuse across calls needs a separate workload and a decision about mutable weights and digest ownership.

Five-process medians for three measured repetitions per process:

- Allocations fell from 623898 to 261399. The final limit was 263148.
- Wall time went from 78524 to 51480 microseconds. CPU went from 78292 to 51315 microseconds.
- Peak RSS went from 26574848 to 27017216 bytes. No memory saving is claimed. Fixture disk growth was zero.
- `ruby -Ilib benchmarks/contracts.rb gate` and `ruby -Ilib benchmarks/contracts.rb resources` passed separate three-process checks. The OS resource meter needed access to the macOS clock rate outside the sandbox.

### Verification and scope

- `bundle exec rspec spec/polyrun/coverage/branch_contract_spec.rb spec/polyrun/partition/placement_contract_spec.rb spec/polyrun/queue/history_contract_spec.rb spec/polyrun/queue/file_store_recovery_spec.rb spec/polyrun/timing/stats_spec.rb --format progress` passed 55 examples. `bundle exec rspec --format json --out tmp/contracts/final.json` reported 1035 examples, zero failures, nine pending and no errors outside examples.
- `POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/contracts/optional.json` failed both toolchain-dependent installation checks. `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/contracts/optional-clt.json` passed 14 examples with zero pending. `ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format progress` passed both optional SQL counter checks.
- In an isolated checkout copy with Ruby 3.4.13, `bundle check` lacked locked development gems. With locally installed RSpec, `ruby -S rspec spec/polyrun/coverage/branch_contract_spec.rb spec/polyrun/partition/placement_contract_spec.rb spec/polyrun/queue/history_contract_spec.rb spec/polyrun/timing/stats_spec.rb --format progress` passed 41 examples with native acceleration false. After `ruby extconf.rb --enable-required-native` and `make` in the extension directory with Command Line Tools selected, `ruby -S rspec spec/polyrun/coverage/branch_contract_spec.rb spec/polyrun/coverage/merge_native_spec.rb --format progress` passed 27 examples with native acceleration true. Hosted CI and alternate engines remain unverified.
- `bundle exec polyrun --suite contracts validate`, `bundle exec rbs -I sig validate` and `git diff --check` exited 0. `bundle exec rubocop --cache false --format simple` passed 428 files.
- `gem build polyrun.gemspec --output tmp/contracts/before.gem` produced 202752 compressed bytes. `/usr/bin/time -p ruby usr/bin/release.rb --build-only --output tmp/contracts/artifacts` produced 203776 Ruby and 200704 Java gem bytes in 0.40 wall seconds together. One timing observation only. The earlier prepared archives predate these corrections. Nothing was published.
- The operator controls the local directory and worker commands. Worker labels identify leases within the queue. File permissions control access. Coverage fragments contain paths. Queue files retain worker labels, lease IDs, paths and timestamps. The pressure report retains aggregate metrics and synthetic result digests. The audited path has no browser, HTTP identity, hosted service, learned model or account lifecycle. This pass did not audit release credentials or independent network filesystems. No interactive UI changed.

## Next

Review the release candidate separately. If a capacity-based strategy is wanted, specify remapping behavior before changing the established penalty semantics.

## Source

- [Collector](../../lib/polyrun/coverage/collector_blob.rb), [fragment serialization](../../lib/polyrun/coverage/merge/formatters.rb), [Ruby merge](../../lib/polyrun/coverage/merge_merge_two.rb) and [native merge](../../ext/polyrun_coverage_merge/coverage_merge.c).
- [Shard scores](../../lib/polyrun/partition/hrw.rb), [weight examples](../../spec/polyrun/partition/hrw_spec.rb) and [greedy assignment](../../lib/polyrun/partition/plan_lpt.rb).
- [Proposed contract checks](../plans/20261219102146_executable-mathematical-contracts.md).
