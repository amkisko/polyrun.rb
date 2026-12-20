# Reuse verified completions across queue workers

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep the queue lock and all file and directory synchronization points. Reuse an open queue directory only during one exclusive operation. Treat the optional metadata hint as disposable. Preserve the counter snapshot and completion log as the recovery inputs.

## Effects

- Avoid repeated scans of previously verified retry completions across claims, worker handoffs and fresh queue readers on filesystems with distinct change timestamps.
- Reject invalid checkpoint offsets and checksums before recording another completion. Verify the recorded lease change before replaying an interrupted partial acknowledgement.
- Compare ledger and completion order under process contention. Add a disposable guest interruption after the second of two partial lease replacements.
- Reduce allocations for single-path acknowledgements and reclaims. Four of eleven trials met the resource limits. At 128 paths, median allocations fell from 25646 to 24752 objects. Reclaims still read the remaining counter snapshot between small acknowledgements.
- Measure repeated work after a worker exits between command completion and acknowledgement. Keep the batch default and the separate 2048-lease limit unchanged. The synthetic workload cannot establish a starvation bound.
- Record two independent sets of five samples under one immutable measurement protocol. Report variation without introducing a relative performance threshold.

## Source

- [Read model and commands](../../benchmarks/binding.md#retry-checkpoint-reads)
- [Correctness and pressure evidence](../issues/20261219234044_queue-completion-reads-and-contention.md)
- [Mixed retries, worker loss and history](../../benchmarks/binding.md#mixed-retry-and-worker-loss)
- [Allocation trials](../../benchmarks/mixed-episode.json)
