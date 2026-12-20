# Preserve retry history and skip unchanged counter writes

## Participants

Andrei Makarov (@amkisko)

## Decisions

Check retry snapshots against queue metadata and validate quarantine evidence before replay. Preserve the existing per-path counting rule. Reuse a parsed snapshot only after reading identical bytes under the queue lock.

## Effects

- Reject missing or inconsistent retry snapshots after the queue records a checksum. Retain the current lease on failure. Existing snapshots without a checksum gain one on the next counter change.
- Require each quarantine record to agree with the ledger on the path, worker and integer attempt count. Replay recorded outcomes even when the configured retry limit changes.
- Avoid rewriting unrelated counters when acknowledging new work. Continue to write the full counter snapshot when a count changes.
- Extend the contract mutation suite and the restart probe to check retry decisions.

## Source

- [Failure cases and limits](../issues/20261219165832_retry-accounting-and-write-cost.md)
- [Measurement commands](../../benchmarks/binding.md#retry-accounting)
