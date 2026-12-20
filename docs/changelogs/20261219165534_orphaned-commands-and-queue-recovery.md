# Protect commands after worker loss and limit recovery writes

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep the per-lease lock available to the command while it runs. Split returned work into pending files using the queue's configured capacity. Check the original head against recovery evidence before overwriting it.

## Effects

- Primary and diagnostic commands inherit one read-only lock descriptor. Recovery skips a lease still locked by a surviving command. After worker loss, check command effects before explicitly reclaiming a remaining lease.
- Returning a large batch no longer forces each subsequent small claim to rewrite the whole batch. A legacy oversized head can still exceed capacity when there are too few preceding file names.
- Reject invalid chunk capacities and conflicting replay data. Preserve writable path strings in claim results.

## Source

- [Audit and failure cases](../issues/20261219163121_orphaned-commands-and-queue-endurance.md)
- [Measurement and restart procedure](../../benchmarks/binding.md#recovered-queue-pressure)
