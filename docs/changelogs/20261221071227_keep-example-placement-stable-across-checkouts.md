# Keep example placement stable across checkouts

## Participants

Andrei Makarov

## Decisions

Use project-relative example locations for HRW scores. Keep absolute paths for execution, timing lookup and saved assignments. Preserve the existing file-mode scores and the absolute identities of external examples. Apply the same scoring rule to unsaved examples when reusing a stable cost plan.

## Effects

Independent jobs could omit some examples and repeat others when their checkout paths differed. A matching total could conceal the error. Regenerate all matrix plans together on upgrade. The [developer guide](../CHECKING_PARALLEL_RUNS.md) includes an executable check for unconstrained HRW and explains which inputs must agree.

- Before the fix, `bundle exec rspec spec/polyrun/partition/placement_contract_spec.rb` failed all four new examples. `bundle exec polyrun --suite properties property run --id matrix_placement --seed 42 --shrink` confirmed an HRW failure. The same property passed 101 cases after the fix. `bundle exec polyrun --suite properties property replay --id matrix_placement --seed 42 --example-index 0` passed the original example.
- `bundle exec rspec spec/polyrun/partition spec/polyrun/cli_plan_spec.rb spec/polyrun/quality/property_mutations_spec.rb spec/polyrun/coverage/branch_contract_spec.rb spec/polyrun/coverage/merge_native_spec.rb` passed 171 examples.
- `bundle exec polyrun --suite properties property run --seed 42` and `RBENV_VERSION=3.4.13 ruby -Ilib bin/polyrun --suite properties property run --seed 42` each passed 405 cases. The new checks compare assignment counts across independent plans and coverage sums across different reduction orders.
- `RBENV_VERSION=3.4.13 ruby -S rspec spec/polyrun/partition/{placement_contract,matrix_manifest}_spec.rb` passed 13 examples.
- `bundle exec rspec --format progress --out tmp/matrix-suite.log` exited zero. After both new properties were in place, `bundle exec polyrun parallel-rspec --workers 5 --merge-failures > tmp/matrix-parallel.log 2>&1` ran all 207 spec files and all five workers exited zero. The merge read six failure fragments for five workers, so use the worker exits for this result.
- `DEVELOPER_DIR=/Library/Developer/CommandLineTools POLYRUN_TEST_NATIVE_INSTALL=1 BENCH_MEMORY=1 STACKPROF=1 BENCHMARK_IPS=1 bundle exec rspec spec/polyrun/coverage/native_install_spec.rb spec/performance --format json --out tmp/matrix-optional.json` passed 14 examples. `ruby -ractive_support -ractive_support/notifications -S rspec spec/polyrun/spec_quality/sql_counter_spec.rb` passed two.
- `RUBOCOP_CACHE_ROOT=tmp/rubocop-cache make lint` checked 491 files without offenses and validated the signatures.
- The example in the guide checked four entries across two shards from an extracted gem. The checker verifies assignments only. A runner report is still required to establish execution.

## Source

- [Placement contract](../../spec/polyrun/partition/placement_contract_spec.rb)
- [CI manifest check](../../spec/polyrun/partition/matrix_manifest_spec.rb)
- [Property checks](../../benchmarks/property_checks.rb)
