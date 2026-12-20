# RFC 0019: Mutation coverage and comparable results

- Type: Standards Track
- Status: Draft
- Created: 2026-12-19
- Author: Anonymous contributor
- Feature Name: mut-mutation-coverage
- Requires: [CORE](0013-core-quality-contract.md)

## Summary

Account for every planned, distinct source mutation, merge outcomes across workers and compare detection rates on compatible inventories. Reuse the mutation engine and keep line coverage independent.

## Motivation

A high detection rate can conceal an incomplete shard, a runner that selected zero tests or a smaller operator set. Reviewers need to see which mutations survived and which ones were never assessed.

## Guide-level explanation

```sh
polyrun mutation plan --subject 'Stack#push' --total 2 --output plan.json
polyrun mutate --inventory plan.json --shard 1 --total 2 --fragment part1.json
polyrun mutate --inventory plan.json --shard 2 --total 2 --fragment part2.json
polyrun mutation merge --inventory plan.json -i part1.json -i part2.json --output merged.json
polyrun mutation gate --input merged.json --min-score-bp 9000
```

All examples assume mutation and mutation.coverage are enabled. The inventory is an optional binding for the existing mutate workflow. Legacy invocations remain unchanged. A fragment must be collected even when its worker reports a surviving mutation.

## Reference-level explanation

### Inventory

Before running tests, resolve explicit selectors to unique definitions through the existing graph and mutation operators. Reject unresolved, ambiguous or truncated selections. Deduplicate identical resulting edits on the same input. Expose candidate, invalid_syntax, duplicate and planned counts. The first three categories describe preparation. Require candidates = planned + invalid_syntax + duplicate, classifying invalid syntax before deduplication. Never truncate the requested universe silently. Reject a globally empty inventory.

For each syntax-valid edit compute id as the canonical digest of [logical_source_id, original_file_digest, start_byte, end_byte, replacement_digest]. Byte offsets are zero-based and end-exclusive. logical_source_id is a public symbolic alias resolved from trusted local settings. Digest the raw original and replacement bytes separately. Keep the sorted unique set of generating operator names as metadata. Assign a duplicate edit to the alphabetically first matching subject for sharding and primary aggregation. Never count the same edit twice.

A polyrun.inventory/1 payload contains run_id, scope_digest, context_digest, total, subjects, entries and inventory_digest. run_id is a fresh opaque local invocation token with no host or account component. Each entry contains id, subject alias, operator labels, logical_source_id, byte range, both content digests and shard. Scope binds selector policy, aliases, operator revisions and filters. Context binds declared runner adapter, command revision, fixture revision, runtime and relevant settings. Compute inventory_digest over the ordered payload excluding itself and run_id. Sort entries by id. Do not store raw code or executable instructions.

Use schema for the payload name. total counts shards. subjects is a sorted array of unique public aliases. Entry keys are id, subject, operators, logical_source_id, start_byte, end_byte, original_file_digest, replacement_digest and shard. Sort operator names in ASCII order. Serialize an insertion with start_byte = end_byte. A selector may reference multiple definitions only through explicit pattern expansion. A single observed method must resolve to one definition, including a module function exposed through a different call name. Require positive source evidence for such an alias. Reject ambiguous mappings instead of rewriting all singleton selectors.

Retain the existing deterministic sorted subject sharding. Each subject has exactly one one-based shard. The plan is authoritative for assignments. Workers MUST re-resolve local trusted selectors, regenerate their edits and verify inventory and current source identity before running them. Reject changed source or incompatible settings. The plan cannot supply a command. An empty shard must return an explicit empty fragment.

### Execution and merge

Run an unchanged baseline per nonempty shard. Require success, positive executed test count, a complete test report and no runner errors. Bind the test selection to the adapter's stable identity. Fail-fast may shorten a mutant run only after a genuine assertion failure. For coverage mode require a trusted adapter that distinguishes assertions, setup errors and empty selections. A raw process exit code is insufficient for this mode.

A polyrun.fragment/1 payload has schema, run_id, inventory_digest, shard, total, baseline and results. Baseline records status and test count. Each result includes id, outcome, reason, executed_tests and assertion_failures. Require one terminal result per assigned edit. The collector classifies absent results as INCOMPLETE. Never substitute results from an earlier run.

- KILLED requires exit 1, a positive executed count and a test assertion attributable to the mutant run with no infrastructure failure.
- SURVIVED requires exit 0, a nonempty completed selection matching the baseline and no failing assertions.
- INCOMPLETE includes missing work, absent baseline, runner error, signal, timeout, excess output, invalid report and zero tests. Keep the reason. A worker failure cannot count as a detection.

Merge by run_id, inventory_digest and assigned shard. Exact canonical duplicate fragments are idempotent. Reject conflicting retries, unexpected IDs, duplicate result IDs within a fragment, inconsistent totals, mixed runs and out-of-shard results as INVALID. Missing shards, including empty ones, or missing results make the merge INCOMPLETE. Materialize missing IDs once. Sort the merged results by id. Retain the inventory reference and per-shard baseline evidence so a gate can recheck coverage. Merge success establishes completeness only.

Use baseline.status = PASS with baseline.executed_tests > 0 for nonempty successful shards. An empty shard uses EMPTY, count 0 and an empty results array. A failed baseline uses INCOMPLETE and makes every assigned result incomplete. The merged data object contains inventory, baselines indexed by decimal shard number, results and missing_shards. The gate MUST recompute counts from those entries. Neither a supplied percentage nor a successful merge substitutes for a gate. mutation.coverage requires a configured adapter ID, a trusted logical source alias mapping, and enabled: true in addition to the mutation switch.

### Scores and comparisons

Let N = planned, K = killed, S = survived and I = incomplete. Enforce N = K + S + I globally and for every subject. Report completion = (K + S) / N, conservative detection = K / N and evaluated detection = K / (K + S). An empty denominator is null. Per-operator views may overlap and MUST be marked nonadditive. An annotation of equivalence or unreachable code never silently removes an edit. Show annotations separately.

Gate only when N > 0, I = 0 and all evidence is present. For min_score_bp in 0..10000, default 10000, require 10000 × K ≥ min_score_bp × N using integer arithmetic. Optional --max-survivors is an additional inclusive bound. A missed threshold is FAIL. No threshold can override missing evidence.

An optional --baseline comparison requires a complete earlier report with matching scope and context. Compare exact common IDs and list added and removed IDs separately. Report killed_to_survived and survived_to_killed. A --no-new-survivors gate rejects both regressed common IDs and added surviving IDs. No common IDs makes a requested matched comparison INCOMPLETE. Never report removal or source movement as an improvement. Changed file bytes can invalidate all matches for that file. Require explicit review to replace the baseline.

Start with an opt-in RSpec adapter. It must distinguish assertion failures from setup, teardown, load and outside-example errors and detect empty execution. Until those distinctions are available, report INCOMPLETE. Keep equivalence annotations outside the raw score.

## Security considerations

Use isolated project copies and existing staging limits. Keep raw source, paths, commands, exception text and stdout out of public coverage payloads. Treat inventories as local artifacts. Digests provide identity, never authorization. Resolve file aliases only in the trusted checkout. Do not upload generated edits.

## Conformance

- With K = 9, S = 1 and I = 0, 9000 basis points passes and 9001 fails. With K = 9, S = 0 and I = 1, evaluated detection is 100 percent and the gate is INCOMPLETE.
- Reverse fragment order, duplicate an identical fragment and require the same totals. Drop an empty shard, then supply a conflicting replacement. Expect INCOMPLETE then INVALID.
- An empty test baseline, a setup error exiting 1 and a killed process must never improve K. Two operators producing identical bytes count once.
- For old outcomes [KILLED, SURVIVED] and new outcomes [SURVIVED, KILLED] on the same IDs, the aggregate is unchanged and --no-new-survivors fails.

## Registrar

Reserve mutation.coverage, mutation plan, mutation merge, mutation gate, mutate --inventory and mutate --fragment. New payload schema names are inventory, fragment and the CORE mutation.merge report.

## Drawbacks

Strict runner evidence needs adapters. File digests sacrifice longitudinal matches after unrelated edits. Plans and fragments consume storage.

## Rationale and alternatives

A fixed inventory makes missing work visible. Counting process failures as detections or averaging shard percentages would distort the result. Automatically matching edited source by line proximity can associate unrelated mutations.

## Prior art

[PIT mutation concepts](https://pitest.org/quickstart/basic_concepts/) describe the distinction between mutation outcomes and ordinary code coverage.

## Unresolved questions

Which additional runner reports can prove complete selection and assertion attribution without relying on process exit alone?

## Implementation profile under review

For direct RSpec commands, require positive execution evidence in the existing runner as well. Attach an additional formatter in the staged process. An unsuccessful setup, empty selection, pending-only selection, missing formatter report or changed selection cannot establish detection. Preserve exit-based handling of arbitrary commands whose runner is unknown. Qualify assignment and outcome comparisons with local fixtures before exposing a coverage gate.
