# Detect hidden batch failures and measure scheduling decisions

## Participants

Andrei Makarov (@amkisko)

## Decisions

Prioritize a reproducible mismatch between a batch result and the final command status. Evaluate timing predictions by the load they produce on later runs. Keep the queue exit policy, scheduler and warning thresholds unchanged during research. All local checks use the current Ruby tree. No new dependency or service is required.

## Effects

### 1. Directed pairs reveal a hidden failure

High impact, reproduced with the real CLI and RSpec. One example sets a process-local value. The next expects an unset value. The order A then B fails. B then A and both singletons pass. With one worker and a batch of two, both `--on-failure exit` and `requeue` return 0 after printing a failed RSpec run followed by two successful singletons. Both report two completed paths and zero failed batches.

[WorkerLoop](../../lib/polyrun/queue/worker_loop.rb) deliberately acknowledges successful isolated retries. The failed order need never run again. For an ordered sequence S, the implication "every singleton passes, therefore S passes" is false. A correct count of completed paths cannot establish that the batch passed. A separate control with batch size one runs both passing singleton commands but reports one successful batch. [The parent](../../lib/polyrun/cli/run_queue_command.rb) counts successful worker exits in that field.

Reproduce with `bundle exec ruby tmp/math-research/pair.rb` after saving this probe. It creates a temporary suite and removes it when done.

```ruby
require "tmpdir"
require "open3"
require "json"
cli = File.expand_path("bin/polyrun")
Dir.mktmpdir do |dir|
  Dir.chdir(dir) do
    File.write("a_spec.rb", 'RSpec.describe("writer") { it("writes") { ENV["POLYRUN_PAIR_DEMO"] = "1" } }')
    File.write("b_spec.rb", 'RSpec.describe("reader") { it("starts clean") { expect(ENV["POLYRUN_PAIR_DEMO"]).to be_nil } }')
    files = %w[a_spec.rb b_spec.rb]
    File.write("paths.txt", files.join("\n") + "\n")
    rspec = [RbConfig.ruby, "-S", "rspec", "--order", "defined", "--format", "progress"]
    run = ->(*argv) { Open3.capture2e({"POLYRUN_PAIR_DEMO" => nil}, *argv) }
    [files, files.reverse, *files.map { |f| [f] }].each do |order|
      output, status = run.call(*rspec, *order)
      p [order, status.exitstatus, output.lines.grep(/examples?,/).map(&:strip)]
    end
    [["exit", 2], ["requeue", 2], ["exit", 1]].each do |mode, batch|
      queue = "#{mode}-#{batch}"
      output, status = run.call(RbConfig.ruby, cli, "run-queue", "--workers", "1", "--batch", batch.to_s,
        "--on-failure", mode, "--dir", queue, "--paths-file", "paths.txt", "--", *rspec)
      p [queue, status.exitstatus, output.lines.grep(/examples?,|done pending/).map(&:strip)]
    end
  end
end
```

[Wei and colleagues, TACAS 2021](https://link.springer.com/chapter/10.1007/978-3-030-72016-2_15) study systematic coverage of adjacent test pairs under a single-dependency model. Apply the idea at the level of files that actually share a process. For n distinct files there are n(n-1) directed pairs. A complete order covers n-1 adjacent pairs, so at least n orders are necessary for n > 1. Measure the pairs actually executed within a batch. Splits, runner reordering, shared fixtures and dependencies on several earlier tests limit the inference. The result above establishes possibility, not frequency in user suites.

### 2. Bound the opportunity for a better schedule

Assume one indivisible job per file, fixed nonnegative integer durations in microseconds, identical workers, no pins, no shared contention and no setup cost. Let P be the peak load of the plan made using training times and evaluated on the holdout. Let U be a feasible peak from LPT with holdout times. By the longest job and average load bounds in [Saberi, lecture 1, lemmas 1 and 2](https://web.stanford.edu/class/msande319/Approximation%20Algorithm/lec1.pdf), for m workers:

```text
L = max(max(t), ceil(sum(t) / m))
L <= OPT <= min(U, P)
max(0, P - U) <= P - OPT <= P - L
```

Reports three and four share 179 files. For five workers, L = 61,696,802, U = 61,696,878 and P = 76,481,809. This places the gap to the optimum between 14,784,931 and 14,785,007 microseconds. Even an exact solver could improve the hindsight plan by at most 76 microseconds under these assumptions. Actual parallel speedup remains unknown. The [earlier replay](20261219112705_queue-scheduling-and-timing.md) used the same two reports.

### 3. Evaluate predictions on later runs

Run `ruby -Ilib benchmarks/forecast.rb --sample`. The [sample](../../benchmarks/forecast-sample.json) holds per-file durations in chronological columns. Row order preserves the original lexical tie break without retaining file names. Null means missing. The [probe](../../benchmarks/forecast.rb) compares the most recent observation, maximum, arithmetic mean, median and exponential smoothing with equal weight on the latest observation and previous estimate. Round forecasts to integer microseconds. The maximum here represents the largest run total for a file. It is not necessarily the weight emitted by a particular timing producer.

[Hyndman and Athanasopoulos, section 5.10](https://otexts.com/fpptr/tscv.html) describe rolling-origin evaluation. Use only preceding runs for prediction. The retrospective comparison restricts each fold to files with passed examples in all reports through that holdout. Evaluate cold starts separately. [Elmachtoub and Grigas](https://arxiv.org/abs/1710.08005) motivate evaluating the decision induced by a prediction. This probe uses direct replay, without fitting their model.

The first four reports yield three folds, each with 175 files. Only the third fold has three prior observations. For five workers on that fold the replayed peaks in seconds were 84.042 for last, 80.810 for maximum, 79.307 for mean, 71.767 for median and 74.202 for smoothing. Median had the largest mean absolute file error at 0.966 seconds. Maximum had the smallest at 0.884 seconds. At three workers the last observation produced the smallest peak of 101.106 seconds.

On the fifth report, median gave the lowest replay peak among these candidates at two, three and five workers on the 175 common files. At five workers the median gave 28.197 seconds, the last observation 31.212 seconds and the maximum 32.131 seconds. This comparison followed an unusually slow run. The suite changed between runs and the host was uncontrolled. Four overlapping folds do not support choosing a new default.

Also compare the total variation distance between duration shares. Divide each file time by the total time of its own run, giving shares p and q. With positive totals, the distance is half the sum of absolute differences. Multiplying an entire run by a positive constant leaves these shares unchanged. The change in the share of any fixed worker is bounded by the distance because the positive differences sum to exactly that amount. This bounds a fixed assignment. An ordering change can move work between workers. A zero predicted total gives no defined distance.

### 4. Separate test sensitivity from the mutation score

On the last contracts run, 22 detected mutants yielded 14 distinct sets of failing example selectors. Seven mutants had only one detecting example each. Four different examples accounted for those single detections. The smallest set covering the recorded failures has eight selectors. This is a property of the observed matrix. It gives no assurance that rerunning just those selectors will reproduce the failures. [Noemmer and Haas, summary](https://www.teamscale.com/hubfs/Publications/2020-test-suite-minimization-swqd.pdf) report lost fault detection after test suite minimization in their study. Keep the full suite.

For this small report use exact set cover by bit masks. Each test covers the mutants for which it failed. For each distinct mask, retain the least number of tests reaching each union with or without that mask. This can grow exponentially. Use only on the small contracts selection. Regenerate with `bundle exec polyrun --suite contracts mutate`. Save this probe and run `ruby tmp/math-research/matrix.rb tmp/mutation-contracts.json`. Check baseline success, failure counts and complete output before interpretation.

```ruby
require "json"
data = JSON.parse(File.read(ARGV.fetch(0)))
raise unless data.fetch("baseline").fetch("code") == "BASELINE_OK"
rows = data.fetch("results").map do |r|
  failures = r.fetch("stdout").scan(/^rspec (\S+) #/).flatten.uniq
  count = r.fetch("stdout")[/\d+ examples, (\d+) failure/, 1]
  raise unless r["code"] == "KILLED" && failures.size == Integer(count) && failures.any?
  failures.sort
end
tests = rows.flatten.uniq
masks = tests.map { |t| rows.each_index.sum { |i| rows[i].include?(t) ? 1 << i : 0 } }
cost = {0 => 0}
masks.uniq.each do |mask|
  cost.to_a.each do |covered, size|
    union = covered | mask
    cost[union] = [cost.fetch(union, tests.size), size + 1].min
  end
end
puts JSON.pretty_generate(mutants: rows.size, distinct_signatures: rows.uniq.size,
  tests: tests.size, single_witness: rows.count(&:one?), indispensable: rows.select(&:one?).flatten.uniq,
  minimum_cover: cost.fetch((1 << rows.size) - 1))
```

### 5. Check concurrent histories

[Herlihy and Wing, section 2.2](https://www.cs.columbia.edu/~wing/publications/HerlihyWing90.pdf) define linearizability using a legal sequential explanation respecting real-time precedence. Extend the [bounded sequential model](../../spec/support/queue_state.rb) with operation start, end and reply events. First check complete calls by trying orders consistent with all non-overlapping calls. Include empty claims, stale acknowledgements and a worker holding multiple leases. Then model interrupted calls with possible completions and the documented recovery points. A missing reply alone cannot determine whether a claim took effect. Queue correctness does not guarantee exactly-once command execution.

### 6. Quantify uncertainty in failure warnings

[VarianceReport](../../lib/polyrun/timing/variance_report.rb) flags failure fractions above 0.3 from three runs onwards. For independent binary trials with a constant failure probability of 0.3, the [binomial distribution](https://itl.nist.gov/div898/handbook/eda/section3/eda366i.htm) gives the probability of observing at least k failures out of n. The same one-third observed fraction triggers the flag at all three sample sizes. The corresponding tail probabilities are 0.657 for 1/3, 0.1163 for 100/300 and approximately 0.0000429 for 1,000/3,000. These are conditional probabilities of data under a fixed rate. They are not probabilities that a test is flaky. Retry clustering, shared failures, multiple comparisons and counts that include events without runs preclude a blind significance gate.

```sh
ruby -Ilib -rpolyrun -e '[3, 300, 3000].each{|n|k=n/3; w=Polyrun::Timing::VarianceReport.analyze("a"=>{runs:n, failures:k, mean:1}); term=7**n; rest=0;k.times{|j|rest+=term;term=term*(n-j)*3/((j+1)*7)};p [n,w.first[:kind],Rational(10**n-rest,10**n).to_f]}'
```

### Reproduction and limits

The original reports stay local. The first four came from the two earlier investigations, and the fifth came from this investigation. Regenerate the anonymous columns and compare the emitted metrics byte for byte with the original replay. Retain all files when freezing, then intersect separately for each fold.

```sh
ruby -Ilib -r ./benchmarks/scheduling -e '
runs = ARGV.map { |path| Scheduling.file_times(path) }
rows = runs.flat_map(&:keys).uniq.sort.map { |key| runs.map { |run| run.fetch(key, nil) } }
puts "[", rows.map { |row| "  " + JSON.generate(row) }.join(",\n"), "]"
' tmp/contracts/first.json tmp/contracts/final.json tmp/next/full.json tmp/next/holdout.json tmp/math-research/full.json > benchmarks/forecast-sample.json
ruby -Ilib benchmarks/forecast.rb tmp/contracts/first.json tmp/contracts/final.json tmp/next/full.json tmp/next/holdout.json tmp/math-research/full.json > tmp/math-research/five.json
ruby -Ilib benchmarks/forecast.rb --sample > tmp/math-research/replay.json
cmp tmp/math-research/five.json tmp/math-research/replay.json
```

The comparison passed. `bundle exec rspec spec/polyrun/partition/forecast_spec.rb` initially exposed a missing probe, then acceptance of an incomplete run, then a missing sample reader. The added checks reject a reported run error, an inconsistent example count or a negative passing duration before replay. `bundle exec rspec --format json --out tmp/math-research/full.json` ran 1,057 examples with zero failures and nine pending before the sample example was added.

`bundle exec rspec spec/polyrun/partition spec/polyrun/queue/worker_loop_spec.rb spec/polyrun/cli_run_queue_spec.rb spec/polyrun/timing --format progress` passed all 166 examples with the final sample. `bundle exec rubocop --cache false --format simple spec/polyrun/partition/forecast_spec.rb` and `git diff --check` passed. This research introduces no runtime changes, performance ceilings, new dependencies or outbound telemetry. The scripts use local reports and temporary test processes. Numerical bounds concern replayed durations only.

## Next

1. Follow the [worker and report audit](20261219120158_worker-and-report-outcomes.md) for the subsequent fix and regression checks. An isolated pass can release a path but cannot erase a failed batch.
2. Collect comparable sequential histories and parallel wall times for the same revisions and worker counts. Compare forecast-induced peak gaps, share error, missing-file coverage and worker movement. Include a global slowdown control. Keep the default until repeated held-out results support changing it.
3. Exercise overlapping queue histories and add independent tests around the single-witness mutations. Use the binomial calculation only for inputs with known trial semantics.

## Source

- [Earlier contract design](../plans/20261219102146_executable-mathematical-contracts.md)
- [Scheduling and recovery checks](../../benchmarks/binding.md)
- [Regression cases for the forecast probe](../../spec/polyrun/partition/forecast_spec.rb)
