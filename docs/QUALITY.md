# Graph edits and quality checks

Polyrun implements Ruby graph indexing, guarded source edits, mutation generation, execution, observation, and command measurements within the gem. These commands use Ruby standard libraries, including Prism. No additional graph or mutation package, executable, source checkout, or database is required. The consuming project's test command still needs its ordinary dependencies.

The commands are opt-in. See [Quality configuration](QUALITY_CONFIGURATION.md) for activation, shared defaults, per-feature settings, and every configurable limit.

## Property checks

The experimental commands implement part of [RFC 0013](../rfcs/0013-core-quality-contract.md) through [RFC 0018](../rfcs/0018-fault-injection.md). Configure [an explicit suite](QUALITY_CONFIGURATION.md#property-settings). In a trusted file such as `test/stack_properties.rb`, register a named check.

```ruby
require "polyrun/property"

g = Polyrun::Property
g.check(:stack_size, input: g.integer(min: 0, max: 10), examples: [0, 10]) do |n, check|
  stack = Array.new(n)
  stack.push(1)
  check.assert(:one_more, stack.size == n + 1)
end
```

```bash
polyrun --suite checks validate
polyrun --suite checks config quality.property
polyrun --suite checks property run --id stack_size --seed 42 --cases 100 --shrink
polyrun --suite checks property replay --id stack_size --seed 42 --index 0
polyrun --suite checks property replay --id stack_size --seed 42 --example-index 1
```

The example runs 102 accepted cases. The first generated input is 6. The second explicit example is 10. Indices start at zero. Omit `--id` on a run to select all registered properties in ID order. Omit the seed to request a random unsigned 64-bit seed. Use short public labels matching `[a-z][a-z0-9_]{0,63}` for properties, assertions and optional `--run-id`.

Use the [built-in generators](../rfcs/0014-gen-property-generators.md#discovery-and-value-domain) for integers, booleans, constants, weighted lists of elements, text, arrays, tuples, records and unions. Call `check.assume(boolean)` before assertions to discard a generated case. Discards advance the index without filling a slot. Every accepted case needs a boolean assertion. A false assertion must fail under the same label twice. Each evaluation gets a fresh copy of the input. All callbacks share one Ruby child per invocation. Create and release mutable fixtures inside the callback, including on early exit. Treat selected Ruby files as trusted code with the caller's permissions.

Read the exit status and the single JSON report together. PASS (0) covers the requested sample. FAIL (1) records a confirmed violation. INVALID (2) covers disabled features and invalid requests. INCOMPLETE (3) includes unstable failures, callback errors, missing assertions and exhausted resources. The run stops at the first confirmed failure per property. Use `data.replay`, or each row under `data.properties`, to find the original index, seed and label. Seed replay uses current definitions and external state. It does not require saving any input. A discarded replay is incomplete.

With `--shrink`, the runner tests smaller candidates, including explicit examples, and confirms each accepted improvement. `--max-attempts N` limits proposals. A budget stop retains the original failure. A local minimum describes only the tested neighborhood. Unions currently stop reduction with `partial`. Reports omit raw inputs and child streams. Ranks, labels and seeds can still disclose information about inputs. Use synthetic data. Optional `--output PATH` requires a fresh relative file in an existing directory and a filesystem supporting hard links. A concurrent publication failure returns INCOMPLETE.

### Verify a failure

Declare [public revisions and optional private storage](QUALITY_CONFIGURATION.md#verification-and-disposable-fixtures) before the original run. For a failing check called `copy`, use a fresh report path and the actual retained filename.

```bash
polyrun property run --id copy --seed 42 --output report.json
polyrun property replay --report report.json --id copy
polyrun property replay --case private/FILE.polyrun-case.json --mode regression
```

The default `verify` mode checks the recorded failure against the current generator, examples, public fixture digests, declarations and runtime context before calling the property. Trusted definition files still run during discovery. A matching failure twice returns FAIL with reason `reproduced`. Two passes return INCOMPLETE. Only a retained case permits `regression`, which allows a changed workload revision and reports two passes as `fixed`. Keep the assertion and fixture contracts unchanged. Set up fresh state for each evaluation. Digests detect inconsistencies and do not authenticate the producer.

### Sequential checks and fault plans

Use [the queue example](../spec/polyrun/quality/state_machine_spec.rb) to define a machine with an initial model, a fresh subject, an observation, cleanup, guarded commands and invariants. Each prediction returns the next model and expected result. A command declared with `reject: true` must preserve the model and observed projection. Return JSON values with string keys for snapshots. Choose `--steps N` between 1 and 1000 per case, default 25.

Use [a disposable fault check](../spec/polyrun/quality/fault_spec.rb) with a separate plan and explicit permission. For example, run `polyrun property run --id store --faults lost_ack --enable-faults --cases 1 --seed 42`. The control runs first. The scheduled run must trigger every declared exception in order, recover the same projection and release its fixture. Reports total requested and fired events across primary cases and show the latest trace. Keep the adapter in a dedicated suite. Use seed and index for replay with the same plan or step count. Revision verification, retention and shrinking currently cover ordinary checks only.

In this checkout, run `bundle exec polyrun --suite properties property run --seed 42` to check queue recovery, percentile ranks, matrix placement and coverage sums. See [Checking parallel runs](CHECKING_PARALLEL_RUNS.md) for independent expectations, negative controls and a CI example. Run `bundle exec polyrun --suite properties mutate` to exercise operator edits in queue recovery and percentile calculation.

## Graph workflow

```bash
polyrun graph --enable index --json
polyrun graph --enable inspect 'Account#save' --calls --callers --callees --json
polyrun graph --enable inspect --control-plane --json
polyrun graph --enable plan change.json --json
polyrun graph --enable check PLAN --json --prove -- bundle exec rspec
polyrun graph --enable apply PLAN --json
```

Every graph command accepts `--root PATH` and `--timeout SECONDS`. State is stored under `.polyrun/graph`. Indexing parses source without executing it. It scans `lib` and `app` when present; otherwise it scans the project excluding development artifacts. The JSON index reuses unchanged source snapshots. Method identifiers, call identifiers, byte ranges, source fingerprints, and provenance describe the indexed source. Statically resolved edges are labeled `static_guess`; dynamic dispatch remains `unknown`. Lifecycle and signal inspection is a naming heuristic, not proof of runtime control flow.

Selectors accept an exact subject such as `Account#save` or `Account.build`, a node identifier, or `path:lib/account.rb#save`. A bare method name must resolve uniquely. Ambiguous selectors fail rather than choosing a definition.

A change description is JSON or safe YAML:

```json
{
  "snapshot": "snapshot-HASH",
  "operations": [{
    "op": "replace_call_name",
    "node": "call-ID",
    "expect": {"name": "old_name", "fingerprint": "HASH"},
    "replacement": "new_name"
  }]
}
```

Take the snapshot and call fields from index and inspect output. Planning supports this operation only, with a default ceiling of 1,000 distinct call edits. It validates expected tokens, applies byte edits to an isolated project copy, checks Ruby syntax, and emits a bounded diff. It does not rename every definition or infer dispatch equivalence.

Check verifies that sources are unchanged, syntax is valid, and the intended staged hashes match. An optional prove command runs in the staged tree; its Gemfile and library path point there. Tests that explicitly load an outside checkout do not validate the staged edit. A successful check creates a receipt binding metadata and all staged files. A failed prove revokes previous approval. Apply rejects missing receipts, changed staged files, changed originals, added source files, symbolic links, and overlapping graph commands.

`--prove` accepts the selected command's exit status; it does not establish a mathematical proof. Test success covers the executions tested. The selected command must return failure when its required checks fail or remain incomplete. Receipts bind staged bytes; they do not certify external commands, loaded dependencies, or runtime method lookup.

Apply uses per-file atomic replacement with backups and a recovery journal. An ordinary write failure restores originals. If the process stops during apply, the next apply attempts recovery before verifying that sources are unchanged. Recovery refuses to overwrite an unrelated edit. This is a cooperative local editing protocol; it does not provide a whole-tree atomic filesystem commit, protection from concurrent non-cooperating writers, or certified power-loss durability.

Rebuild a deleted index from source with `graph index`. Recreate deleted plans from the change description and check them again; receipts cannot be reconstructed as approvals.

## Mutation testing

```bash
polyrun mutate --enable --subject 'Account#save' --workers 2 --timeout 120 -- bundle exec rspec
polyrun mutate --enable --subjects-file subjects.txt --shard 1 --total 3 -- ruby -Ilib test/probe.rb
polyrun mutate --enable --plan PLAN --max-mutations 1000 -- ruby -Ilib test/probe.rb
polyrun mutate --enable --observed tmp/observed.json -- ruby -Ilib test/probe.rb
```

Arguments after `--` are the actual test command. Polyrun generates syntax-valid mutations of literals, comparison and arithmetic operators, and method bodies using Prism. The Ruby API accepts operator objects implementing `call(node)` for extension. This initial operator set does not cover every Ruby construct or establish semantic equivalence.

Subjects are exact method subjects or wildcard patterns using `*`. Subjects are deduplicated and sorted before deterministic one-based sharding. Missing or ambiguous definitions fail. There is no implicit whole-program run. Empty CI shards succeed with zero results. Plan selection targets methods containing the planned calls. It does not apply the plan first.

Observed selection requires a complete observation. Observed operator names are literal. For a direct `module_function` declaration or static `module_function :name` copy in the same module body, the selector can resolve `Owner.name` to the unique indexed `Owner#name`. When one explicit singleton definition and one export compete in the same file, the later definition or export wins. Dynamic copies without a unique static target require an explicit subject. Recollect observations after source changes.

A successful baseline runs before mutations in a separate project copy. Each unique mutation then runs in a new isolated copy, with one source edit. For direct `rspec`, `bundle exec rspec` and `ruby -S rspec` commands, Polyrun adds a formatter. The baseline must execute tests. The mutant must execute the same selection. Exit 1 requires an expectation failure in the example body for `KILLED`. Setup, teardown, unexpected errors, changed selections or incomplete reports cannot earn a detection. Exit 0 with matching evidence yields `SURVIVED`. Other commands, including shell wrappers, still rely on exit 0 for `SURVIVED` and exit 1 for `KILLED`. Timeouts, excessive output, unavailable commands, signals, and other exit statuses are incomplete results and never count as detections. Any undetected or incomplete result fails the invocation. The command's exit-status contract matters: a test runner that uses exit 1 for unrelated setup errors cannot distinguish those errors from test failures.

The default worker ceiling is 32. The default mutation ceiling is 1,000; both are configurable. Each command defaults to a 300-second timeout and 1 MiB combined output; retained diagnostics are limited to 16 MiB. Default project staging permits at most 10,000 regular files and 64 MiB, with at most 1 GiB cumulative copied bytes per mutation invocation. Hidden directories, dependency caches, build outputs, symbolic links, and key files are excluded. The project-root `coverage` report tree is excluded by path so nested library directories named `coverage` still stage. Projects depending on excluded inputs need an explicit self-contained test setup.

Polyrun runs these tools against its own checkout. `make properties` validates the properties suite and runs it with seed 42. `make graph` indexes `lib`. `make mutate` runs the self suite and then the properties suite. `make observe` and `make measure` run through `polyrun --suite self` with a shared focused quality-spec command. `make quality-self` runs properties, graph, mutate, observe, and measure. Graph stays enabled in the root config. Mutation, observe, and measure stay disabled at the root so nested quality CLI specs do not inherit the self workload; the `self` suite enables them. Mutation uses the operator family as the CI green gate. A full-operator assessment of the same subjects closed detectable suite gaps and accepted two behavioral equivalents; details are in the undetected-mutation assessment review. The quality CI job runs `make properties` and `make quality-self`.

The experimental Ruby API `runner.inventory(subjects, total: n)` requires exact subjects and direct RSpec. Run each one-based shard with `plan.run(i)` and pass all returned fragments, including empty shards, to `plan.merge(fragments)`. Its PASS means the collection is complete. Compare two complete runs with the later plan's `compare(before, after)` to detect lost kills even when totals match. This in-process check does not provide a persistent CLI inventory or a coverage threshold.

The JSON report names the Polyrun engine, baseline, selected subjects, executed mutations, per-case result, and aggregate `killed` / `survived` counts (detected vs undetected). `--output PATH` also writes it to a file. Counts are unavailable when the run is incomplete.

## CI composition

Run the project's normal parallel suite and coverage merge before a narrower mutation selection:

```bash
bundle exec polyrun run-shards --workers 2 --merge-coverage -- bundle exec rspec
bundle exec polyrun mutate --enable --subjects-file subjects.txt --shard 1 --total 3 --workers 2 --output mutation-1.json -- bundle exec rspec
```

Repeat the mutation job for shard numbers 1 through 3 with the same subject file. Mutation shard numbers are one-based; the existing worker environment uses its own documented index convention. Keep each job's report as an artifact and use the command's status as its gate. Use `graph check PLAN --prove -- bundle exec rspec` to test a staged edit before apply. These commands stay independently useful; a graph plan is not required for mutation testing.

## Observation and measurement

```bash
polyrun observe --enable --output tmp/observed.json -- ruby -Ilib test/probe.rb
polyrun measure --enable --label tests --output tmp/measurement.json -- bundle exec rspec
polyrun measure --enable --ceilings ceilings.json -- ruby -Ilib test/probe.rb
```

Observe injects an opt-in Ruby TracePoint hook through RUBYOPT. It records bounded call counts, named subjects, and relative paths within the requested root. It skips anonymous owners, records no arguments or receiver values, and disables injection into descendants. Missing or truncated observations are not complete mutation selections. Observation proves calls in that run, not test coverage or static dispatch.

Measure reports wall time, orchestrator CPU, waited child CPU, an orchestrator resident-memory sample, and command status. Memory is not child peak RSS; CPU is only an energy proxy. Ceilings fail closed for invalid or unavailable metrics. Local pressure commands, isolated full-process RSS measurements, and their limits are documented in [the benchmark binding](../benchmarks/quality-binding.md).

All child commands use argument arrays, bounded output, a finite timeout, and process-group cancellation. Project tests and prove commands execute with the caller's authority. Copies isolate source edits, not filesystem or network access. Reports may contain project paths and command diagnostics; review them before sharing.
