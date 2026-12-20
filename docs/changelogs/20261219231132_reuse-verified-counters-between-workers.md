# Reuse verified counters between workers

## Participants

Andrei Makarov (@amkisko)

## Decisions

- Check the counter file and completion log separately. Reuse an unchanged verified counter file across worker turns and recheck all completions since the checkpoint whenever the log advances.
- Preserve the queue format, recovery checks and directory syncs. Serialize each deferred completion batch once for its checksum and append. Reuse the read buffer when folding the verified completion log.

## Effects

- Reduce repeated counter reads when workers alternate. A fresh reader, reclaim or final acknowledgement still reads the checkpoint. Completion log reads can still grow quadratically.
- Reduce peak process memory in the wide path test. Keep latency acceptance separate from byte and memory results.

## Source

- [Audit and limits](../issues/20261219230304_alternating-queue-workers.md)
- [Reproduction](../../benchmarks/binding.md#alternating-queue-workers)
- [Handoff regressions](../../spec/polyrun/queue/checkpoint_reads_spec.rb)
