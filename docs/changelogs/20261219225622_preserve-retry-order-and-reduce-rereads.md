# Preserve retry order and reduce repeated checkpoint reads

## Participants

Andrei Makarov (@amkisko)

## Decisions

- Validate the ordered retry and failure subsequences during recovery. For each path, failures occupy its final occurrences within that reclaim. Require the corresponding worker and path in the ledger.
- Reuse verified checkpoint information for small acknowledgements only while the same store can confirm unchanged files under the lock. Preserve the existing queue format, append protocol and directory syncs.

## Effects

- Reject an interrupted reclaim with permuted retries, permuted failures or failures reassigned between workers sharing a path. Restoring the original intent allows recovery.
- Reduce logical reads on repeated acknowledgements. A fresh store still reads the checkpoint and completion suffix. See the [audit](../issues/20261219224549_retry-read-cost-and-mixed-recovery.md) for measurements and unresolved timing variation.

## Source

- [Replay examples](../../spec/polyrun/queue/mixed_retry_spec.rb)
- [File changes and competing stores](../../spec/polyrun/queue/checkpoint_reads_spec.rb)
- [Reproduction and limits](../../benchmarks/binding.md#retry-checkpoint-reads)
