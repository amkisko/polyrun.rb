# Quality contracts and replay

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep the supplied attribution and Draft status. Check the cited precedents, separate proposed compatibility from measured behavior and exercise a generated case against Polyrun itself. Keep existing suites off by default.

## Effects

### Contrary pass before source review

- CORE and REPLAY. Hashing arbitrary definitions conflicts with the public evidence policy when constants contain private values. A seed cannot recreate external state. Test changing definitions, mutation during an assertion, invalid identifiers and excessive draws.
- GEN and SHRINK. Budget exhaustion, discarded attempts and alternate assertion failures can look like success or a smaller counterexample. Check explicit examples and negative rounding. Independently compute the vector.
- STATE and FAULT. A skipped guard is not a rejection test. A recorded schedule is not evidence that a hook fired. Require observations and a separate control.
- MUT. An exit code of one alone cannot distinguish an assertion from failed setup. Aggregate scores can hide missing or exchanged outcomes. Check the local observation issue separately.
- HISTORY. Seven iterations cannot identify a population tail. Pin the percentile convention and test half ties against the actual cooker. Reject incompatible or incomplete histories before comparing numbers.
- This review shares context with the implementation. Use independent executable examples and identify assumptions that remain untested.

### Source checks on 2026-12-19

- CORE, supported. [RFC 2119](https://www.rfc-editor.org/rfc/rfc2119.html) and [RFC 8174 section 2](https://www.rfc-editor.org/rfc/rfc8174.html#section-2) give the capitalized requirement vocabulary. [RFC 8785 sections 3.1 and 3.2.3](https://www.rfc-editor.org/rfc/rfc8785.html#section-3.2.3) require restricted JSON and UTF-16 code unit ordering of keys. Ordinary Ruby JSON and sorting do not establish conformance. Defer public fingerprints until tested with duplicate names, invalid Unicode and non-BMP keys.
- GEN and SHRINK, supported with a design difference. [Hypothesis strategies](https://hypothesis.readthedocs.io/en/latest/reference/strategies.html) document bounded composition and simplification. [Replaying failed tests](https://hypothesis.readthedocs.io/en/latest/tutorial/replaying-failures.html) distinguishes database replay and explicit examples. Hypothesis excludes explicit examples from shrinking. Here the 91 example reduces to 10 under the same label while zero violates a different assertion.
- REPLAY, supported for the supplied vector only. The independent computation below gives four matching words and residues 6, 2, 0, 8. This does not demonstrate compatibility across arbitrary code revisions.
- STATE, supported. [Hypothesis state machines](https://hypothesis.readthedocs.io/en/latest/stateful.html) describe rules, preconditions and invariants. Polyrun adds explicit rejection effects and trace identity as proposed requirements.
- FAULT, partially supported. [SQLite testing section 3.2](https://www.sqlite.org/testing.html) exercises simulated I/O failures and integrity checks. It provides no evidence that a Ruby exception reproduces an OS crash.
- MUT, supported. [PIT basic concepts](https://pitest.org/quickstart/basic_concepts/) separate survived, killed, uncovered and abnormal outcomes. Attribution, inventory binding and the proposed thresholds remain local design choices.
- HISTORY, partially supported. [BenchmarkDotNet jobs](https://benchmarkdotnet.org/articles/overview.html) and [exporters](https://benchmarkdotnet.org/articles/configs/exporters.html) illustrate structured runs and reports. The quantile convention comes from [Cooker](../../lib/polyrun/benchmark/pressure/cooker.rb). Checking lengths 1 through 10000 found no p95 rank differences on this runtime. Seven points select the maximum. These checks do not establish significance.

```sh
ruby -rdigest -e 'w=4.times.map{|j|Digest::SHA256.hexdigest("polyrun.draw.1|42|stack_size|0|#{j}")[0,16]};p w,w.map{|v|v.hex%11}'
ruby -e 'p (1..10000).select{|n| ((n-1)*0.95).round!=((n-1)*95+50)/100}.take(10)'
```

### Regression experiments

- The CLI started with 7 failures in 7 examples. The generator file initially failed to load. After adding both, a child output flood exposed a process cleanup race. The supervisor now checks that a denied group termination really left no group. Separate tests check the opposite case.
- The observed module fixture started with 2 failures in 4 examples. The [observation issue](20261219225314_observed-module-function-mutation.md) records the source ordering and selector results.
- Further failures exposed duplicate settings, abbreviated enablement, report publication, a shrink callback exceeding the deadline, inactive search flags, a missing resource reason and a rank outside the safe JSON integer range. The last three boundary examples failed before correction and all nine passed after correction.
- Run `bundle exec polyrun --suite properties mutate` with the default three attempts. The original property detected 5 of 6 edits. The survivor decremented the recorded reclaim attempt. Checking both lease IDs and attempt numbers raised detection to 6 of 6 on the same mutation IDs. The [regression](../../spec/polyrun/quality/property_mutations_spec.rb) checks baseline counts, distinct IDs, assertion evidence and matching property for each edit. This experiment uses the existing mutation engine. It does not claim inventory or shard coverage.
- In an isolated checkout, change `.round` to `.floor` in `Cooker.percentile` and `selected.reverse_each` to `selected.each` in `FileStore#reclaim_matching!`. Run `ruby -Ilib bin/polyrun --suite properties property run --seed 42 --shrink`. Both explicit cases failed. Replaying cooker example 1 and queue example 0 reproduced the respective labels.
- From clean sources, substitute 0.96 only for the 0.95 fraction in the rank calculation and change `count < limit` to `count != limit` in `FileStore#reclaim_paths`. Repeat the run. All three explicit examples passed. The generated inputs below each reproduced a confirmed FAIL in the edited copy and PASS on the original. The queue rank fell from [13, 11] to [5, 0]. The rank check hit 200 proposals and retained its failure. The edits stayed in a temporary copy. Neither experiment demonstrates a defect in the original queue or percentile code.

```sh
ruby -Ilib bin/polyrun --suite properties property replay --id cooker_rank --seed 42 --index 2
ruby -Ilib bin/polyrun --suite properties property replay --id queue_recovery --seed 42 --index 0
```

### Validation

- `bundle exec polyrun --suite properties validate` succeeded. `bundle exec polyrun --suite properties config quality.property` returned a 60 second child limit and 100 generated cases per ID.
- `bundle exec polyrun --suite properties property run --seed 42` passed 203 cases. On MRI 3.4.13, `RBENV_VERSION=3.4.13 ruby -Ilib bin/polyrun --suite properties property run --seed 42` also passed 203 cases.
- `bundle exec rspec spec/polyrun/quality/{property*,command,observed_functions}_spec.rb` passed 39 examples on MRI 4.0.10. `RBENV_VERSION=3.4.13 POLYRUN_COVERAGE=1 POLYRUN_COVERAGE_BRANCHES=1 ruby -S rspec spec/polyrun/quality/{property*,observed_functions,command}_spec.rb` passed the same 39 in an isolated copy.
- `bundle exec polyrun --suite contracts mutate` detected 32 of 32. `bundle exec polyrun --suite outcomes mutate` detected 8 of 8. Both baselines passed. Each detection had an RSpec failure in captured output.
- The following three separate runs passed 5, 203 and 2003 cases respectively. The retry policy and sample count vary together. These are bounded correctness checks. Do not compare their timings as a performance history.

```sh
POLYRUN_QUEUE_MAX_ATTEMPTS=1 ruby -Ilib bin/polyrun --suite properties property run --seed 42 --cases 1
POLYRUN_QUEUE_MAX_ATTEMPTS=2 ruby -Ilib bin/polyrun --suite properties property run --seed 42 --cases 100
POLYRUN_QUEUE_MAX_ATTEMPTS=3 ruby -Ilib bin/polyrun --suite properties property run --seed 42 --cases 1000
```

### Whole checkout and package checks

- `bundle exec rspec --format json --out tmp/quality9/final.json > tmp/quality9/final.log 2>&1` produced 1188 examples, 0 failures, 9 pending and 0 errors outside examples. `bundle exec polyrun report-junit -i tmp/quality9/final.json -o tmp/quality9/final.xml` and `xmllint --noout tmp/quality9/final.xml` succeeded. The XML contained 1188 cases and 9 skips.
- The two commands below covered the pending groups with 14 and 2 passing examples respectively. These counts overlap the main run.

```sh
DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/quality9/optional.json > tmp/quality9/optional.log 2>&1
ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format progress
```

- `bundle exec rubocop --cache false --format simple` found no offenses in 470 files. `bundle exec rbs -I sig validate` and `git diff --check` exited 0. The path manifest matched the sorted spec glob.
- `/usr/bin/time -p ruby usr/bin/release.rb --build-only --output tmp/quality9/artifacts` completed in 0.41 seconds on the local macOS runner. `wc -c tmp/quality9/artifacts/*.gem` reported 222208 bytes for Ruby and 219136 for Java. Both packages verified with `Gem::Package#verify` and contained the worker. No publication or Java runtime test took place.
- The packaged [guide](../QUALITY.md#property-checks) and [configuration](../QUALITY_CONFIGURATION.md#property-settings) were exercised in a temporary directory with the extracted Ruby gem. Validation and inspection succeeded. The run passed 102 cases and both replays passed one each. The guide puts configuration before commands, explains incomplete results and distinguishes sampled passes from confirmed failures. JSON is intended for a parser and wraps on narrow terminals. There is no interactive loading state. Rendered documentation on a narrow screen remains untested.

## Next

- Keep the RFCs in Draft. Review the direct RSpec behavior with more runner versions. Persistent mutation plans, serialized fragments and coverage thresholds remain open.
- Qualify more workloads and hosts before selecting runtime-specific performance ceilings. Keep paired estimation separate from independent history. No default process-parallel runner or relative gate.
- The disposable adapter covers scheduled exceptions. Stateful and fault-case retention, shrinking those traces, additional fault actions and automatic external-state restoration remain outside the implementation.

## Source

- [Draft series and links to all eight proposals](../../rfcs/0013-core-quality-contract.md)
- [Earlier property plan](../plans/20261219165804_executable-properties-and-queue-contracts.md)
- [Implemented commands](../QUALITY.md#property-checks)
- [Self checks](../../benchmarks/property_checks.rb)
- [Engineering change](../changelogs/20261219233645_property-checks-and-observed-methods.md)

## Follow-up audit

Ranked checks for the local CLI, property callbacks, mutation workers and their reports. No external service, physical device, learned system, browser, cloud deployment, identity provider or native extension changes. The test checkout and its code are trusted. Evidence files must be treated as data. Use disposable fixtures, public revision labels and no host identifiers. CPU time is the local energy proxy.

1. High impact, high confidence, observed. The mutation runner accepted an empty RSpec baseline and counted eight setup failures as detections. Check execution and assertion evidence at the worker boundary. Reject missing shards and compare outcomes by mutation ID before deriving totals.
2. High impact, high confidence, observed. The selector chose a superseded singleton for both duplicate bodies and an unresolved dynamic export. Reject conflicting evidence before staging.
3. High impact, high confidence, observed. Seed replay executed the changed fixture. Keep that mode and require preflight for strict replay. Bound private storage, reject untrusted fields and avoid emitting inputs.
4. Medium impact, high confidence, missing coverage. The queue explorer admits valid operations only. Compare every rejection with the pre-operation projection, then test isolated fault schedules against a clean control.
5. Medium impact, high confidence, missing evidence. Qualify multi-process replay and equivalent independent measurements before adopting thresholds.

### Follow-up disposition

This audit and the implementation share context. The regression fixtures, subprocess observations and stored samples provide the checks below. The earlier assessment describes the checkout before these changes.

1. Verified replay, supported for ordinary checks. [Replay regressions](../../spec/polyrun/quality/verified_replay_spec.rb) reject a changed public fixture, altered descriptor, contradictory index and counts, duplicate keys, invalid strings, home expansion, unsafe numbers and tampered retained branch choices. Missing or public-readable private cases fail before the property callback. A staging regression first copied an owner-only case into a project copy. Staging now excludes the reserved case suffix. Seed replay still works with retention disabled. Revision labels and synthetic public inputs are caller declarations. The worker loads trusted Ruby before matching definitions and cannot independently verify the surrounding environment.
2. STATE and FAULT, supported for the measured subset. [Sequential checks](../../spec/polyrun/quality/state_machine_spec.rb) reused the queue explorer across 60 states and 160 transitions. Each additional rejected ACK must preserve the observation. [Disposable schedules](../../spec/polyrun/quality/fault_spec.rb) require a clean control, ordered triggers and release checks. A second regression exposed last-case counts replacing totals. The report now sums requested and fired events across primary cases and keeps the last trace.
3. MUT, supported for local direct RSpec. [Execution checks](../../spec/polyrun/quality/rspec_mutation_spec.rb) distinguish expectations from empty runs and hook errors. The stricter check initially left 2 outcomes, 14 contracts and 5 self edits incomplete. Add explicit success expectations for valid operations. Keep unexpected exceptions incomplete. The [property attribution control](../../spec/polyrun/quality/property_mutations_spec.rb) checks all six edits against the corresponding confirmed failure. [Inventory controls](../../spec/polyrun/quality/mutation_inventory_spec.rb) cover missing shards, conflicting duplicates, inconsistent selections and swapped outcomes with equal totals. Other command wrappers still depend on their exit-code contract.
4. HISTORY, supported for independent samples. The [two records](../../benchmarks/qualification.json) have the same protocol digest and different content digests. The five-sample medians were 315.713 and 320.672 ms, with median absolute deviations of 0.395 and 1.964 ms. Sample variances were 112.0142015 and 18.6765103 square milliseconds. The small samples do not qualify a relative gate.
5. Process replay, limited to the [recorded probe](../../benchmarks/binding.md#mixed-retry-and-worker-loss). MRI 3.4.13 and 4.0.10 agreed on all 12 indexed inputs, including two confirmations, with ten passes and two deliberate failures per schedule. Maximum serial and four-process invocation times were 338564 and 374675 microseconds on 3.4.13 and 330751 and 382673 on 4.0.10. A three-second callback hit the one-second child timeout on both, returning INCOMPLETE in 1134664 and 1134303 microseconds including startup. No late marker appeared. These observations are local maxima, not guaranteed deadlines.

### Follow-up validation

- `BUNDLE_FROZEN=true bundle exec polyrun --suite properties property run --seed 42` passed 203 cases without discards.
- `for suite in properties outcomes self contracts; do BUNDLE_FROZEN=true bundle exec polyrun --suite "$suite" mutate --output "tmp/verification/$suite-final.json" > "tmp/verification/$suite-final.log" 2>&1; echo "$suite $?"; done` returned zero for each suite. Detected 6, 8, 7 and 32 edits respectively. The 53 results cover 50 distinct IDs. All 47 direct RSpec rows recorded at least one failing expectation and zero errors.
- `for version in 3.4.13 4.0.10; do RBENV_VERSION=$version ruby -S rspec spec/polyrun/quality/{fault,verified_replay,observed_functions,mutation_inventory,rspec_mutation,pressure_history,state_machine,property_mutations,tool_limits}_spec.rb; done` passed 51 examples per runtime. `for version in 3.4.13 4.0.10; do RBENV_VERSION=$version ruby -S rspec spec/polyrun/quality/{property_generation,property_boundaries,property_cli}_spec.rb; done` passed another 21 per runtime.
- `ruby -rjson -e 'JSON.parse(File.read("benchmarks/qualification.json"))["records"].each{|r|x=r.dig("summary","statistics");avg=x.sum.fdiv(x.size);variance=x.sum{|v|(v-avg)**2}/(x.size-1); p [avg/1e6,variance/1e12,Math.sqrt(variance)/1e6] }'` gave the two sample variances above.
- The [queue follow-up](20261219234044_queue-completion-reads-and-contention.md#follow-up-measurements) records the mixed retry and batch probes. See the [usage guide](../QUALITY.md#verify-a-failure) for opt-in settings. The CLI produces a single machine-readable report on success and error. The narrow terminal wraps long JSON. No interactive states or visual UI changed. Rendered documentation still needs human review.

### Final checkout checks

- `BUNDLE_FROZEN=true bundle exec rspec --format json --out tmp/verification/final.json` recorded 1231 examples, zero failures, zero errors outside examples and nine pending.
- `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 BUNDLE_FROZEN=true bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/verification/optional.json` passed 14 examples. `ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb --format json --out tmp/verification/sql.json` passed two. Comparing RSpec IDs found all nine pending examples in those passing sets.
- `BUNDLE_FROZEN=true bundle exec rubocop --cache false --format simple` passed 487 files. `BUNDLE_FROZEN=true bundle exec rbs -I sig validate` and `git diff --check` exited zero. `ruby -e 'abort unless File.readlines("spec/spec_paths.txt", chomp:true)==Dir["spec/**/*_spec.rb"].sort; puts Dir["spec/**/*_spec.rb"].size'` matched 206 paths.
- `/usr/bin/time -p ruby usr/bin/release.rb --build-only --output tmp/verification/artifacts` built Ruby and Java packages in 0.41 seconds. `ruby tmp/verification/package.rb` was a local check using `Gem::Package#verify`, extraction and byte comparison of 32 files per package. Ruby measured 236032 bytes and Java 232960. The extracted Ruby package recorded a confirmed failure and reproduced it via both the report and the retained case using the documented settings. The Java package was inspected only. No publication or remote CI run.
