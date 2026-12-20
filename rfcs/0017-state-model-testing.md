# RFC 0017: Stateful model testing

- Type: Standards Track
- Status: Draft
- Created: 2026-12-19
- Author: Anonymous contributor
- Feature Name: state-model-testing
- Requires: [CORE](0013-core-quality-contract.md), [GEN](0014-gen-property-generators.md), [REPLAY](0015-replay-seed-replay.md)
- Relates: [SHRINK](0016-shrink-counterexamples.md), [FAULT](0018-fault-injection.md)

## Summary

Generate bounded sequences of operations against a fresh subject and an independent reference model. Check the initial state, each observable result and every completed prefix, including explicit rejected operations.

## Motivation

Two commands can behave correctly in isolation and still corrupt state when repeated, reordered or interrupted. A model defines the expected transitions without relying on the subject to compute its own answer.

## Guide-level explanation

This synthetic stack uses an immutable array as its model. A domain-specific subject can replace the second array without changing the model.

```ruby
g = Polyrun::Property
g.machine(:stack, initial: -> { [].freeze }, subject: -> { [] },
          observe: ->(s) { s.dup }, cleanup: ->(s) { s.clear }) do |m|
  m.command(:push, args: g.integer(min: 0, max: 9),
    predict: ->(a, x) { [a + [x], :ok] },
    apply: ->(s, x) { s.push(x).then { :ok } })
  m.command(:pop, args: g.constant(nil), guard: ->(a) { !a.empty? },
    predict: ->(a, _) { [a[0...-1], a.last] },
    apply: ->(s, _) { s.pop })
  m.invariant(:same_contents) { |a, seen| a == seen }
end
```

```sh
polyrun property run --id stack --seed 42 --cases 100 --steps 20
```

Each case starts empty. A pop before the first push is ineligible. A separately declared rejection command can exercise the empty case.

## Reference-level explanation

### Machine definition

Polyrun::Property.machine registers a property with initial, subject, observe and cleanup callables. initial yields a fresh canonical reference state. subject yields a separate fixture. observe produces a read-only domain projection with a declared equality rule. cleanup runs exactly once for each successfully created fixture, including on early termination. Constructors that fail partway must release their own resources.

A command has a unique symbolic ID, an argument generator or pure descriptor factory over model state, optional pure guard (default true), positive integer weight (default 1), pure predict and effectful apply. predict receives a frozen copy of state and arguments and returns [next_state, expected_result]. apply receives only the subject and a separate argument copy. Compare results with exact typed equality by default. Symbolic results are permitted as local tags. Use a declared projection for nondeterministic handles. Predictions MUST NOT query the subject or reuse the implementation being checked.

An explicit rejection command declares reject: true, an expected rejection result and a projection of protected effects. Its predicted state MUST equal the previous state. apply must normalize the expected rejection into the declared result. Require equal before and after projections including protected effects. Undeclared exceptions follow GEN. A false guard skips generation. It does not assert that a real operation is rejected.

### Sequence generation

Require at least one command and one named invariant. The default steps is 25 with range 1..1000. Each case requests exactly that many transitions unless the pure terminal predicate accepts the current state. Evaluate all invariants immediately after initialization. For each step perform the following in order.

1. Check terminal and the remaining budget. A valid terminal may stop a nonempty trace. An initially terminal model requires an explicit initial-state example. Zero generated steps cannot count as a successful generated case.
2. Evaluate guards in ASCII command ID order. An empty eligible set outside a terminal state is INCOMPLETE with reason dead_end. Reject total weight over 2^53 - 1.
3. Draw pick(sum of eligible weights) and select the first cumulative weight strictly above the draw. Generate arguments with the same case stream, then compute the expected transition before invoking apply.
4. Execute one command, compare the return value, observe the subject and run invariants in declaration order against next_state. Record the first violation immediately. Advance the reference state only after these checks pass. Never infer missing intermediate states from the final snapshot.
5. On rejected commands check the protected projection before advancing. A rejected operation counts as an executed step. A discarded trace consumes a GEN discard and requires a fresh fixture.

The runner MUST freeze copied model values and validate transition shapes before applying effects. Fault plans can only interrupt at registered boundaries. This draft schedules sequential commands. Tests of concurrent behavior require explicit controlled scheduling in the fixture. A generated sequence alone cannot prove concurrent correctness.

### Evidence and reduction

Add data.state with requested_steps, executed_steps, terminal_cases, accepted_transitions, expected_rejections and per-command counts. GEN counts cases separately. A failure records the first failing zero-based step, command, phase (initial, result, invariant or rejection) and invariant label. Use command initial for initial-state failures. Shrinking preserves command, phase and label while allowing the index to change.

A retained trace is an ordered array of objects with command, args and choices. For replay, reconstruct the model and validate every guard and argument domain without invoking the subject first. On replay an invalid trace is INVALID. During shrinking a removed prerequisite invalidates that candidate. Never silently insert replacement steps. Stop at the first failing prefix and run SHRINK on that prefix. Require a fresh subject on every trial.

Keep the initial protocol sequential. Use explicit schedules in a separate concurrency harness. In a retained failure, preserve the first failing prefix and its phase. An initial violation has no step index. A terminal predicate cannot convert a generated empty trace into a passing case.

## Security considerations

Commands must resolve through a fixed registry. Traces cannot specify executable code, dispatch arbitrary methods or identify external resources. Use isolated synthetic fixtures and project only the state needed for assertions. Cleanup failure overrides the sequence verdict.

## Conformance

- With explicit push(4), push(7), pop, expect [4] and result 7. A subject that removes the first element fails at index 2 even if a later operation would restore equality.
- Reject an empty pop explicitly and check unchanged contents and effect count. A missing guard prerequisite during shrinking makes that candidate inadmissible.
- Use identical seeds with reversed registration order and unchanged descriptors. Require the same chosen commands. Check no eligible command, premature terminal state and a failed initial invariant separately.
- Fail a command mid-trace, then replay twice. Require fresh fixtures, matching failure identities and exactly one cleanup per created fixture.

## Registrar

Reserve Polyrun::Property.machine, command, invariant, terminal, quality.property.steps, --steps and data.state.

## Drawbacks

A second model and explicit state projections cost maintenance. A model copied from production logic may repeat its errors.

## Rationale and alternatives

Comparing each prefix locates the first divergence. Final-state checks alone can miss transient corruption. Enumerating all command sequences remains useful for small finite domains.

## Prior art

[Hypothesis state machines](https://hypothesis.readthedocs.io/en/latest/stateful.html) illustrate generated commands and model invariants.

## Unresolved questions

What schedule and observation information would be required before extending replay to interleaved commands?
