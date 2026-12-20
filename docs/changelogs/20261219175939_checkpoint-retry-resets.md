# Reduce writes when draining retried work

## Participants

Andrei Makarov (@amkisko)

## Decisions

Use completed paths since a recorded byte offset to clear counters between checkpoints. Keep the existing batch size and the existing per-path counter shared by identical paths.

## Effects

- Verify each quarantine record against its lease's worker and path multiplicity before replay.
- Check the counter file and the relevant completion suffix together. Fold resets into the next snapshot when reclaiming, finishing the queue or reaching the update limits.
- Preserve the completion log with the queue when moving or restoring it. Older writers must stop before upgrading.
- Reduce counter replacement bytes during a successful drain. Rechecking the completion suffix increases logical reads. The measured 16 and 64 path batches allocated more objects than before.

## Source

- [Failure cases and resource comparisons](../issues/20261219174902_draining-retried-work.md)
- [Measurement commands](../../benchmarks/binding.md#draining-retried-work)
