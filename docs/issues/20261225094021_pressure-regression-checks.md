# Pressure regression checks

## Participants

Andrei Makarov

## Decisions

Keep independent history separate from a paired revision comparison. Preserve the observed percentile rule of each existing series. Run local probes and keep timing comparisons advisory until runner qualification.

## Effects

Initial audit of CLI input, aggregation and budget decisions. Three high-confidence correctness findings reproduced with `bundle exec rspec spec/polyrun/benchmark spec/polyrun/quality/pressure_history_spec.rb` (13 examples, 3 failures).

- High, coverage gate. The direct invocation compared 6 fragments against the 10-fragment budget. Bind every dimension before dispatch.
- High, aggregation. A missing wall observation left the entire row count eligible. Require finite values for every sample of a required metric.
- High, targets. A missing measured key passed. Distinguish probe failure from measured zero.

Resource candidates for the record path, in priority order, are repeated full sample serialization, copying normalized observations, repeated per-row validation allocations and percentile sorting. Measure allocation counts, stage times, CPU, peak process RSS and serialized bytes before accepting a change.

### Regression passes

- Repeating the initial command passed 13 examples. The legacy direct gate now requires the recorded dimensions. The Make target supplies them.
- High, evidence storage. The new command initially accepted a report inside the record directory. An output file could occupy a future record ID. Preflight now reserves the whole history directory. Concurrent writers, conflicting IDs, directory links, a full series and tampered content have executable checks. The store trusts the local project owner. It does not authenticate external writers.
- High, execution. A child failure was recategorized as an invalid payload. Only parsing errors now take that path. A failed confirmation retains the first batch. Identical Git references originally shared a directory. A counter fixture reproduced cross-side interference. The runner now checks out both sides independently.
- High, relative arithmetic. One zero throughput reference with an absolute floor hid four drops from 100 to 2. That input now returns INCOMPLETE. The floor still applies and the other pairs contribute to the interval. The independent lower and higher rules agreed with rational arithmetic across 14,520 combinations below. This finite check makes no claim about statistical coverage.
- Medium, policy lineage. Reports now carry effective budgets and exact ratio operands where defined. A suite overriding just the absolute budget initially received INVALID. Suite validation now checks the inherited history definition.
- Review scope included the CLI, trusted local adapters, bounded child processes, data validation, private artifact publication, storage and report recipients. The CLI emits one JSON result and omits child streams. Diagnostic frame names require an explicit private destination. No HTTP, account, multi-tenant, device or learned-system interface participates. The local CI simulation exercised the report and exit code. Hosted job behavior and visual presentation in the CI log remain unverified.

### History pressure episode

- Run `ruby -Ilib benchmarks/history.rb calibrate 32`. The two synthetic p95 values were 19 and 119. The temporary driver `ruby tmp/pressure-work/trials.rb` compared candidate copies using the [binding](../../benchmarks/binding.md#recording-pressure-history). OS process counters required host access. The [episode](../../benchmarks/history-episode.json) records the source identities, all stress and control samples, and the final integrated resource gate.
- The load increased from 32 to 128 observations per metric per sample. All five initial stress processes allocated 98,207 objects. Trials 3 and 7 failed the tighter allocation limit. The other eight preserved the serialized output and passed the trial limits. The largest reduction came from avoiding a range allocation per observation. Canonicalizing the payload once removed repeated traversal. These comparisons start with the initial multi-metric implementation in this change.
- `ruby -Ilib benchmarks/history.rb gate` and `ruby -Ilib benchmarks/history.rb resources` passed. The integrated median was 10,375 objects against 17,895 allowed. Stop after ten trials. Further changes to canonical encoding would affect other evidence consumers and require a separate profile. No remote traffic or stage-specific RSS claims.
- The coverage gate initially missed both time limits and later missed wall time alone. Alternating the original library and the changed library under the same coverage probe also produced a wall miss with the original library. A separate five-run split at 60 files, 80 lines and 10 fragments measured median fixture generation plus encoding at 8,101 microseconds. Drawing the same integers and applying the offset in one pass yielded 3,720 microseconds. Every serialized fixture and merged answer matched its respective initial digest. This changes harness timing. Do not compare old coverage times as evidence of faster production merging.
- `bundle exec rspec spec/polyrun/benchmark/coverage_cooker_spec.rb` first reported two missing digest checks and then passed three examples. `make bench-calibrate && make bench-cooker-gate` passed after the fixture change and the additional digest verification. No existing limit was raised. `ruby -Ilib benchmarks/timing.rb gate` passed.

### Validation

- `ruby -Ilib bin/polyrun -c benchmarks/pressure.yml validate` passed. The [CLI example](../QUALITY.md#pressure-comparisons) recorded two independent controls and compared them successfully. The sample IDs were `reference_20261225` and `candidate_20261225`.
- `ruby -Ilib bin/polyrun -c benchmarks/pressure.yml pressure diff --series timing_merge --base HEAD --candidate HEAD --probe benchmarks/timing_probe.rb` passed on five pairs. With `--base HEAD^1` the differences were 0, 2048, -2048, -2048 and 0, so no direction was established. Keep the CI comparison advisory.
- `bundle exec rubocop --cache false --format simple` passed 504 files. `bundle exec rbs -I sig validate` passed. `ruby usr/bin/release.rb --build-only --output tmp/pressure-work/final-build` passed at 249344 bytes for Ruby and 246272 for Java. Build wall time was 0.274613 seconds.
- `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/pressure-work/optional.json` passed 14 examples. `ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb` passed two examples.

- `bundle exec rspec spec/polyrun/quality/pressure_command_spec.rb -e 'keeps the series'` failed once when a comparison report could occupy a missing parent directory of the history store. The check passed after rejecting the directory itself, its ancestors and its descendants for both reports and profiles.
- `mkdir -p tmp/pressure-work/verified34 && cp -R lib spec benchmarks bin polyrun.yml .rspec tmp/pressure-work/verified34/ && cd tmp/pressure-work/verified34 && RBENV_VERSION=3.4.13 ruby -S rspec spec/polyrun/benchmark spec/polyrun/quality/pressure* --format json --out ../verified34.json > ../verified34.log 2>&1` passed 31 examples on Ruby 3.4.13.
- `POLYRUN_COVERAGE=1 bundle exec rspec --format json --out tmp/pressure-work/final.json > tmp/pressure-work/final.log 2>&1` ran 1268 examples on Ruby 4.0.10 with zero failures and nine optional cases pending. The separate opt-in runs above exercised those cases.
- `bundle exec rubocop --cache false --format simple && bundle exec rbs -I sig validate && ruby usr/bin/release.rb --build-only --output tmp/pressure-work/verified-build > tmp/pressure-work/verified-build.log` passed after the directory fix. The same 504 files passed lint. Both archives retained their sizes and met the 262144-byte and 10 percent growth limits. The build took 0.197716 seconds.
- `git diff --check -- .github benchmarks docs lib spec rfcs && ruby -e 'abort unless File.readlines("spec/spec_paths.txt", chomp: true) == Dir["spec/**/*_spec.rb"].sort'` passed.
- `RBENV_VERSION=3.4.13 ruby -Ilib bin/polyrun -c benchmarks/pressure.yml pressure diff --series timing_merge --base HEAD^1 --candidate HEAD --probe benchmarks/timing_probe.rb > tmp/pressure-work/ci34.json` returned PASS locally with five zero allocation differences. This control used the committed trees on Ruby 3.4.13. The earlier mixed differences were on Ruby 4.0.10. Neither comparison includes uncommitted changes.
- `make properties > tmp/pressure-work/property-validation.log 2>&1 && ruby usr/bin/release_legacy.rb --build-only --output tmp/pressure-work/legacy-build > tmp/pressure-work/legacy-build.log` passed. All 405 generated cases passed with seed 42. The legacy archive was 30720 bytes and the build took 0.122812 seconds.

- `POLYRUN_COVERAGE=1 bundle exec rspec --format json --out tmp/pressure-work/verified.json > tmp/pressure-work/verified.log 2>&1` repeated the full run after the directory fix. The same 1268 examples completed with zero failures and the same nine optional cases pending.
- `ruby -Ilib bin/polyrun --help | grep pressure | fold -w 72` showed the command and opt-in instructions in two lines. Reports are JSON for automation. No interactive screen or loading state is involved.

### Independent threshold check

```sh
ruby -Ilib -rpolyrun/benchmark/pressure/comparison -e '
comparison = Polyrun::Benchmark::Pressure::Comparison.new({})
values = (0..20).to_a + [2**53-1]
count = 0
values.product(values, %w[lower higher], [0,1,1000,9999,10000], [nil,0,10]).each do |base,candidate,direction,bp,bound|
  lower = direction == "lower"
  relative = lower ? candidate <= base*(1+Rational(bp,10000)) : candidate >= base*(1-Rational(bp,10000))
  absolute = bound.nil? || (lower ? candidate <= bound : candidate >= bound)
  expected = (base.zero? && !lower && !bound) ? nil : (relative && absolute)
  actual = comparison.evaluate(base,candidate,{"direction"=>direction,"absolute"=>bound,"relative_bp"=>bp})
  abort unless actual["pass"] == expected
  count += 1
end
puts count'
```

## Next

Collect repeated identical-code controls on each supported runner class before considering blocking timing budgets. Review optional profiles locally. Test only trusted probes and revisions. The comparison does not build native extensions or qualify a compiler.

## Source

- [History](../../rfcs/0020-history-pressure-regressions.md)
- [Paired comparisons](../../rfcs/0021-paired-pressure-comparisons.md)
