# Checking parallel runs

Check which work each job owns before comparing run times. If one job drops an example and another repeats a different example, the total can still match. A passing test command only covers the examples the runner selected.

## Define the expected work

Start with a path list from one revision. Keep repeated entries when they represent repeated work. For a matrix, give every job the same list, shard count, seed, strategy, constraints, weights and timing inputs. Use the same Polyrun version and scoring mode throughout the run.

For each job, record its zero-based index and save its plan in a fresh directory for this run. Account for every index, including empty plans. Convert local paths back to project-relative names before comparing jobs. Compare counts per name with Ruby's `tally`. A set hides duplicates. To catch two jobs exchanging examples, also compare each job with an independently computed assignment.

With `--timing-granularity example`, Polyrun hashes the project-relative `file:line` for `hrw`, `rendezvous` and `weighted_hrw`. The same rule applies when `stable_cost_binpack` uses HRW to place an entry missing from a saved assignment. The manifest retains the local absolute path for execution. Use files inside the project with the same resolved layout on every worker. External files retain their absolute names. In file mode, supply the same relative paths on every worker.

When upgrading, regenerate all plans together. Existing example assignments can change. If you reuse a saved assignment, use the same map in every job. Regenerate it from the shared list and timing data if you want to adopt the new placement for saved entries too.

## Try a matrix check

This [standalone Ruby example](../examples/partition_strategies/check_manifests.rb) checks plain HRW with full scores, an explicit string seed, no constraints and project-relative example locations on POSIX. It computes the winning shard directly from each input and compares the expected counts with each manifest. It requires the expected shard count and job order from the CI configuration.

From the Polyrun checkout, run this Bash example in a fresh temporary directory. It only plans work. The sample locations need no test files.

```bash
set -eu
project=$(pwd -P)
work=$(mktemp -d)
cd "$work"
unset POLYRUN_HRW_FAST_SCORE
mkdir first second
printf '%s\n' sample_spec.rb:1 sample_spec.rb:2 sample_spec.rb:2 sample_spec.rb:3 > paths.txt
plan=(ruby "$project/bin/polyrun" plan --strategy hrw --seed 42 --total 2
      --timing-granularity example --paths-file ../paths.txt)
(cd first && "${plan[@]}" --shard 0 > plan.json)
(cd second && "${plan[@]}" --shard 1 > plan.json)
ruby "$project/examples/partition_strategies/check_manifests.rb" paths.txt 2 42 \
  "$(cd first && pwd -P)" first/plan.json "$(cd second && pwd -P)" second/plan.json
cd "$project"
```

Expect `Checked 4 example entries across 2 shards`. Remove one repeated line from the input list and rerun only the checker. It must exit unsuccessfully. Use the original worker roots when checking downloaded plans. Keep manifests private because they contain local paths.

A matching plan establishes placement only. Collect the runner's results separately. Require a report for each expected run, check errors outside examples and verify executed example identities when the runner provides them. A location can select multiple examples. Keep the runner's exit status even when report conversion succeeds.

## Design a regression check

1. Name the input domain and the observable result. For example, each repeated path must appear as many times across the plans as it appears in the input. Check load balance separately.
2. Compute the expectation another way. For line coverage, add integer counts by line across all fragments. A line with no counts stays `nil`. A measured zero stays zero. Compare both the Ruby fold and the pairwise merger with those sums. For branches, compare each decision and outcome with a [single-process control](https://github.com/amkisko/polyrun.rb/blob/main/spec/polyrun/coverage/branch_contract_spec.rb).
3. Vary one condition at a time. Try a different checkout root, reverse fragment order or change the grouping of additions. Keep the source revision fixed. Restrict order checks to the counts. Metadata can depend on input order.
4. Test the check itself. Drop a repeated entry, exchange work between shards or change a count in an isolated fixture. Verify that the intended assertion fails. A setup error tells you nothing about that assertion.
5. Keep the smallest reproducing input and the assertion label. Record the seed, case index, runtime and settings. Add the case to the regression suite before changing the implementation.

Run the [executable properties](https://github.com/amkisko/polyrun.rb/blob/main/benchmarks/property_checks.rb) from the Polyrun checkout.

```sh
bundle exec polyrun --suite properties property run --id matrix_placement --seed 42 --shrink
bundle exec polyrun --suite properties property run --id coverage_lines --seed 42
```

The matrix check uses three independent plans. The coverage check compares sparse, unequal-length rows of nonnegative integer counts and missing values. The pairwise merger uses the native extension when available. Run with the extension loaded to exercise that implementation. A passing sample covers the inputs and implementations exercised in that run. See [property checks](QUALITY.md#property-checks) for replay and retained cases.
