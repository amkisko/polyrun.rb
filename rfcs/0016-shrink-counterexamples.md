# RFC 0016: Failure-preserving shrinking

- Type: Standards Track
- Status: Draft
- Created: 2026-12-19
- Author: Anonymous contributor
- Feature Name: shrink-counterexamples
- Requires: [CORE](0013-core-quality-contract.md), [GEN](0014-gen-property-generators.md), [REPLAY](0015-replay-seed-replay.md)

## Summary

Reduce a confirmed failing case to a smaller input that still violates the same assertion. Report exactly which local search completed and preserve the original failure independently.

## Motivation

A long sequence may obscure a two-step failure. A reducer that accepts any exception can replace a useful assertion with an unrelated setup error. A global minimum is generally impractical.

## Guide-level explanation

```ruby
g = Polyrun::Property
g.check(:bound, input: g.integer(min: 0, max: 100), examples: [91]) do |n, check|
  check.assert(:within_limit, n < 10)
end
```

```sh
polyrun property run --id bound --seed 42 --shrink --max-attempts 200
```

The example intentionally fails. With sufficient budget the reduced integer is 10. The result remains FAIL. The reduction can be retained as a private regression case under REPLAY.

## Reference-level explanation

### Eligibility and identity

Shrinking defaults off. Explicit --shrink or quality.property.shrink.enabled enables it for a confirmed property failure. Do not shrink incomplete runs, discards or infrastructure failures. Start with the canonical pre-execution value and branch choices. Each candidate MUST satisfy the declared domain and every model precondition. Require the exact REPLAY failure identity on two fresh executions before acceptance. A different assertion, exception type, fault occurrence or failed precondition cannot substitute for the original failure.

### Ordered reduction

Use the following deterministic neighborhood. Traverse the root first, then children left to right, object fields in ASCII order. Within each node use the listed order. Keep the chosen union branch fixed. Never mutate the original or reuse the executed object's state.

1. For an integer x, let t be zero clamped to its inclusive bounds. Try t, then t + trunc((x - t) / 2), then x - sign(x - t). Skip duplicates and x. Boolean true reduces to false. An elements value tries earlier distinct entries in declaration order. Constants have no candidates.
2. For arrays and text of length n, remove contiguous blocks. Start with n - min, halve the length using floor down to 1, and try every start position from zero for each length. Skip zero-length blocks. Next reduce individual elements. For text, use Unicode scalars and try earlier alphabet entries.
3. For tuples and records preserve arity and keys. Reduce one field at a time. For STATE, remove command blocks before reducing their arguments. For FAULT preserve the required trigger.
4. Custom reducers MUST emit a bounded deterministic ordered list of domain values with a declared nonnegative integer rank. A candidate MUST strictly lower the rank. Reject a malformed reducer as INCOMPLETE. An absent reducer makes that node opaque and the result partial.

For built-ins require a strict decrease in the lexicographic pair (total number of value nodes plus total text lengths, sum of leaf ranks). Integer rank is distance to t. Boolean rank is 0 or 1. Text rank is the sum of alphabet indices. An elements value is an atomic leaf ranked by first matching index. Constants rank zero. Include custom ranks as atomic contributions. For state traces count each command as a node. Use exact integer arithmetic.

Skip already considered canonical candidates including their branch choices. Keep this set local to the current best value and reset it after acceptance. Commit the first confirmed improvement in enumeration order, restart at the root and stop when one full pass makes no improvement. Parallel evaluation MAY speculate only if this order, all charged budgets and isolation are preserved. A local minimum means only that this neighborhood contains no confirmed improvement.

### Budgets and evidence

Defaults are max_attempts = 200 candidate proposals and timeout_ms = 5000 per reduction. Charge each proposal before validation, including duplicates. Candidate confirmations are separate executions within the same time budget. Check deadlines before each callback. Do not start a child after the remaining operation deadline. Stop an unresponsive callback using CORE process supervision.

Report data.shrink with status (local_minimum, partial, budget, unstable or error), reason, proposals, executions, accepted, discarded, duplicates, elapsed_ms, original_rank and best_rank. Preserve both replay variants when retention is permitted. A complete search with opaque nodes is partial. Deterministic proposal exhaustion or an optional shrink timeout leaves the original confirmed FAIL intact and records budget. A candidate that changes result on confirmation stops reduction with unstable. Keep the last confirmed value. Fixture cleanup failure, invalid reducer output, loss of required evidence or interruption of the whole operation yields INCOMPLETE with the original violation preserved.

A candidate passing its assertions or rejected by an assumption is skipped. Infrastructure errors stop reduction. Never promote a reduced value automatically to a permanent test or edit a user's source.

Encode any rank component above 2^53 - 1 as a decimal string. A budget stop names the exhausted setting in reason and records its effective numerical limit.

Keep union branches fixed. Explicit examples are eligible for reduction, including a failure before any generated case. Integer division truncates toward zero, including for negative distances. Excluding the unchanged value is part of enumeration. Once proposed, duplicates consume budget. Count confirmation executions separately from proposals.

## Security considerations

Every candidate is executable work under the original isolation and resource policy. Keep candidate values, raw errors and intermediate traces out of shared reports. A timeout MUST clean up all children before returning control.

## Conformance

- With the example above the accepted sequence is 45, 22, 11, 10. No value below 10 fails. With one proposal, the first trial is 0 and the best value remains 91.
- For arrays failing on the presence of two equal integers, check the label and the domain after every accepted change. A different assertion on the empty array cannot qualify.
- An alternating pass and failure cannot become a reduced counterexample. A reducer returning its own input indefinitely MUST terminate under the contract.
- Verify identical accepted sequences with different worker counts when no time bound intervenes. A replay of the retained best case MUST recover the same failure identity.

## Registrar

Reserve quality.property.shrink with enabled, max_attempts and timeout_ms, plus data.shrink, --shrink, --no-shrink and --max-attempts.

## Drawbacks

Two executions per improvement increase runtime. Fixing union branches can leave simpler examples unexplored.

## Rationale and alternatives

An ordered first-improvement search produces a clear replay trail. Exhaustive search grows rapidly. Random candidate order makes minimal examples sensitive to scheduling.

## Prior art

[Hypothesis strategies](https://hypothesis.readthedocs.io/en/latest/reference/strategies.html) describe how different value domains simplify. Hypothesis [excludes explicit examples from shrinking](https://hypothesis.readthedocs.io/en/latest/tutorial/replaying-failures.html). This draft includes them.

## Unresolved questions

What equivalence evidence would justify a future cross-branch search?
