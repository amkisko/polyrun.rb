# Executable mathematical contracts for Polyrun

Design proposal for maintainers. See the [implementation and remaining limits](../issues/20261219102146_branch-coverage-and-partition-checks.md).

## Participants

Andrei Makarov (@amkisko)

## Decisions

Choose a few observable rules that span methods. For each, state the valid inputs, what may change, what must stay true and how to compute an expected result independently. Express the rule in a short RSpec example using Ruby collections, integer arithmetic or a small state machine. Leave argument plumbing, formatting and one-off error messages to ordinary examples.

Start with the [reproduced branch merge failure](../issues/20261219102146_branch-coverage-and-partition-checks.md). It shows why checking a producer and a consumer separately can miss a defect. The same investigation found a weight interpretation to settle and a bounded partition check that passed. These outcomes need different responses.

## Next

### 1. Preserve coverage counts across workers

For the same source revision, identify a branch by file, decision and arm. Let `hits(F, b)` be the count for branch `b` in worker fragment `F`. For distinct fragments covering the same decision, require

```text
hits(merge(A, B), b) = hits(A, b) + hits(B, b)
```

Generate fragments with the real collector. Compare each arm with a control execution using the same calls in one process. Test both input orders, then three fragments with both groupings. Compare counts by identity. Worker metadata, timestamps and file initialization counts can differ. Adding a fragment twice can double its counts.

Use the same fixtures for Ruby and native merges. Neither implementation alone defines the expected result. Require the current failure before repair, matching counts afterwards and preserved support for previously accepted branch arrays. Keep exact line arithmetic covered by the [existing boundary tests](../../spec/polyrun/coverage/native_integer_contract_spec.rb).

### 2. Separate placement correctness from balancing policy

For a fixed layout of `m >= 1` shards, let `I` be the input after the documented normalization and `S[j]` the manifest paths of shard `j`. Count occurrences, including duplicate paths.

```text
For every path p, count(I, p) = sum(count(S[j], p) for j in 0...m).
```

Extend [current partition examples](../../spec/polyrun/partition/plan_spec.rb) to repeated paths, empty shards and overlapping rules. Compute expected normalized names from the fixture. Verify that pins take precedence over serial rules and saved assignments wherever constraints apply. Check saved placements at and just above the imbalance threshold. Treat the threshold as a decision to reuse a placement, not a bound on the final load.

For greedy placement, compare small integer cases with a direct scan that recomputes each load. Include ties and zero costs. Keep a case such as `[3, 3, 2, 2, 2]` on two shards. The greedy maximum is 7, while a split into `[3, 3]` and `[2, 2, 2]` reaches 6. Requiring an optimal answer would incorrectly reject this strategy.

For unpinned HRW paths with fixed seed, scoring mode and existing weights, adding shard `m` must keep each old assignment or move it to `m`. Under the existing penalty convention, increasing only shard `j`'s positive weight must make its new paths a subset of its old paths. Check the inclusion for individual paths before studying aggregate proportions.

### 3. Check queue histories against a small reference model

Use a temporary queue, two workers and inputs such as `[a, a, b]`. Model the pending list, each lease and its owner, completed occurrences and quarantined occurrences. At each successful operation or completed recovery, require the following multiset equality. The plus sign adds occurrence counts.

```text
initial = pending + sum(lease.paths for each active lease) + done + quarantined
```

Generate short sequences of claim, partial acknowledgement, reclaim, stale acknowledgement and reopen. Check that refused acknowledgements leave recovered state unchanged. Include the retry limit per path and distinguish the number of leases from the number of leased occurrences. Compare public replies, drain remaining work and check the completion and failure records. Counts alone can hide a substitution.

Extend [existing recovery cases](../../spec/polyrun/queue/file_store_recovery_spec.rb) at the point where a lease becomes visible. An interruption before publication must restore pending work. After publication the lease must survive a lost reply. Reopening twice without a new command must leave the same logical state. Assume a working file lock and process interruption. This does not guarantee exactly-once execution of a worker command or durability under power loss.

### 4. Decide whether to expand

- Keep each change separate. Reduce a failure to the smallest input or command sequence and preserve it as a regression example. Record the input domain, seed when used, runtime and observed result.
- Compare the old and extended suites on the same known fault or selected [mutations](../QUALITY.md#mutation-testing). Check a dropped occurrence, an ignored pin or an omitted count. Separate incomplete runs from detected faults. Keep broader generation only where it catches additional errors at an acceptable measured cost.
- Run the focused specs and `bundle exec rspec` after each implementation change. Report skipped native cases separately. A finite pass covers the enumerated inputs.
- Consider a separate model checker only if important crash or concurrency sequences remain impractical to explore in Ruby. No new dependency, proof command or public API is proposed.

## Source

- [Earlier verification scope](20261116152529_formal-verification-extension.md), [queue and partition recovery](../issues/20261218052933_queue-and-partition-audit.md), [shard layouts](../../rfcs/0003-shard-layouts.md) and [coverage merge](../../rfcs/0004-coverage-merge.md).
- [Ravi and Coblenz, An Empirical Evaluation of Property-Based Testing in Python](https://cseweb.ucsd.edu/~mcoblenz/assets/pdf/OOPSLA_2025_PBT.pdf). Their mutation study found more detections per property test on average. Section 3.4 limits what can be inferred about causality, other languages and maintenance cost.
- [Hypothesis stateful tests](https://hypothesis.readthedocs.io/en/latest/stateful.html) illustrate comparing generated action sequences with an independent in-memory model.
- [Newcombe and colleagues, Use of Formal Methods at Amazon Web Services](https://courses.cs.washington.edu/courses/cse452/23wi/papers/newcombe-et-al-use-of-formal-methods-at-amazon-web-services.pdf). The case studies concern design errors and discuss the separate question of whether executable code implements a checked design.
