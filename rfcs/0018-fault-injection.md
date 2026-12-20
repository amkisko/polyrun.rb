# RFC 0018: Bounded fault injection

- Type: Standards Track
- Status: Draft
- Created: 2026-12-19
- Author: Anonymous contributor
- Feature Name: fault-injection
- Requires: [CORE](0013-core-quality-contract.md), [GEN](0014-gen-property-generators.md), [REPLAY](0015-replay-seed-replay.md)
- Relates: [STATE](0017-state-model-testing.md), [SHRINK](0016-shrink-counterexamples.md)

## Summary

Exercise failure handling at declared points in a test-owned adapter. Require evidence that a selected fault occurred and that the observed recovery satisfied a stated contract.

## Motivation

A retry test can pass because the intended error never happened. An interruption before a write and a lost acknowledgment after that write require different recovery behavior. A reproducible schedule must identify which event occurred.

## Guide-level explanation

A synthetic store writes to a fixture, then returns an acknowledgment through a registered test adapter. Register after_write in the suite with allowed actions [raise_error]. At the call site invoke the proposed interface below.

```ruby
fixture.store(key, value)
faults.at(:after_write) { :acknowledged }
```

```yaml
quality:
  faults:
    enabled: true
    sites: [after_write]
    plans:
      lost_ack:
        - {site: after_write, occurrence: 1, action: raise_error, error: transient}
```

```sh
polyrun property run --id store_retry --seed 42 --faults lost_ack
```

The check retries the operation after the injected error. Compare the durable projection with the uninterrupted run and require exactly one logical write. The choice of logical key and expected result belongs to the test.

## Reference-level explanation

### Activation and scope

Require the property feature, an explicitly enabled quality.faults feature or --enable-faults, a named --faults plan and a registered test-only adapter. --no-faults overrides activation and conflicts with a requested plan. Refuse missing permission before fixture creation. A retained replay plan cannot enable faults. Every site MUST be present in both the configuration allowlist and the registered adapter with the selected action. Ordinary execution without a plan calls the original block exactly once.

The suite must declare disposable fixture ownership, fresh setup, independent verification, cleanup and any permitted virtual clock or private message queue. No ambient service, process, connection or file is an implicit target. The runner must refuse unsupported capabilities. A fault plan controls test adapter behavior only.

### Plan execution

A plan is a nonempty ordered array with at most 32 events. Each event has a site, a positive one-based occurrence and an action. Counts are per site and reset for each case, confirmation and replay. Retries within a case share counters. Reject duplicate (site, occurrence), decreasing occurrences at a site, unregistered labels and extraneous action parameters. Enforce global event order. A later planned event reached early makes the case INCOMPLETE with reason schedule_mismatch.

Supported initial actions are deliberately narrow.

- raise_error requires a registered symbolic error mapped to a fixed test exception. Raise before invoking the wrapped block. To model a lost acknowledgment, place the boundary after the fixture write.
- advance_clock requires an integer duration_ms in 1..60000 and a registered virtual clock. Advance that clock then invoke the block once. Do not sleep or change system time.
- duplicate_delivery requires a registered private test queue. Enqueue two copies of one synthetic message with the same logical key instead of performing the normal single enqueue. The adapter returns its documented enqueue acknowledgment.
- interrupt_attempt raises a registered cooperative interruption before the wrapped block. The supervisor must discard transient state, preserve only the test-owned durable fixture, and start a fresh attempt. This action models controlled interruption and makes no assertion about OS crash behavior.

The default maximum is 3 total attempts and 60000 ms cumulative virtual time per case. Configure max_attempts and max_virtual_ms explicitly for higher budgets. Recovery is an explicit test callback. Never retry arbitrary code automatically. Unexpected real timeouts, worker death or adapter errors are INCOMPLETE. An exhausted declared application retry policy may be an expected result only when explicitly asserted within the runner's limits.

### Comparison and replay

For every accepted input run a no-fault control first, then the planned run from an independent equivalent fixture. The control MUST satisfy its own assertions. A failed control yields INCOMPLETE with reason control_failed and retains its failure identity. Keep both runs on the same input without consuming new generator words. The fault test defines a relation over control output, recovery output and observed side effects. Default to exact equality of the declared projection. Assert retry counts, terminal status and any permitted residual effects explicitly when they matter.

Every required event MUST fire exactly once at its assigned occurrence. A missed trigger is INCOMPLETE with reason not_triggered. A fired event with a violated recovery assertion is a candidate FAIL subject to CORE confirmation of the entire pair. Record data.faults with plan, plan_digest, requested, fired, attempts, virtual_ms, control_status and an ordered trace of site, occurrence, action and disposition. Exclude payloads and wall-clock timestamps. Count the pair as one GEN case.

Revalidate permissions on each replay. A smaller input is admissible only when the required plan still fires in order and the original failure identity remains. Refuse uncontrolled concurrent callbacks at one site unless the adapter serializes events by a declared deterministic order. Always uninstall instrumentation and verify the fixture was released before the next case.

Keep interruption cooperative. Do not claim crash coverage. A fired event is counted before its registered error is raised. A control consumes no planned events. Reject a schedule violation even if the final projection matches. A request to disable faults alongside a plan is INVALID.

## Security considerations

No arbitrary callbacks from configuration, code evaluation, system-wide hooks, live traffic alteration, machine clock changes, destructive storage actions or process targeting. Use local synthetic fixtures. A configuration flag alone cannot establish isolation. If ownership or cleanup cannot be established, stop without injecting another event. Never serialize exception messages or queue contents.

## Conformance

- With the lost_ack plan, assert one control write, one fired error and one durable logical write after recovery. A duplicate durable effect must fail the relation even when the response is correct.
- A plan requesting a second occurrence on a one-call fixture is INCOMPLETE. Check that the next ordinary case triggers no fault.
- Verify that virtual time advances without a real delay and that two queue deliveries share the same logical identity. Refuse an unavailable virtual clock before executing the fixture.
- Interrupt immediately before and immediately after an acknowledged fixture write in separate cases. Check restart state, cleanup count and reproducible event order.

## Registrar

Reserve quality.faults, --faults, --enable-faults, --no-faults, the injected adapter method at and data.faults.

## Drawbacks

Adapters need explicit instrumentation and twice the normal fixture work. Cooperative interruptions cannot model every process or storage failure.

## Rationale and alternatives

Explicit boundaries distinguish operation failure from acknowledgment failure. Timing-driven injection depends on host scheduling and can miss the intended branch.

## Prior art

[SQLite testing](https://www.sqlite.org/testing.html) describes controlled error simulation and verification of recovery.

## Unresolved questions

Which independent ownership checks would be required before adding a disposable child crash mode?
