# Protect executing jobs and keep CI reports separate by run

## Participants

Andrei Makarov (@amkisko)

## Decisions

Hold an independent file lock per executing lease. Keep the queue available to other workers. Use a single observation time for each age-based reclaim. Isolate the coverage job's reports in a fresh temporary directory.

## Effects

- Skip active leases even when their last heartbeat is old. Keep idle leases of the same worker eligible. Reject a second execution under an existing guard.
- Stop age-based recovery on unreadable timestamps. Allow recovery of idle leases by worker after inspection.
- Sync queue records, log writes and directory changes. Keep recovery evidence through interrupted writes.
- Sync the JUnit output before replacement and the containing directory afterwards. Distinguish an uncertain directory update from a failed write.
- Avoid opening nonexistent lock files during bulk recovery. Share one ledger timestamp per commit and reduce copies of unchanged lease values.

## Source

- [Failure witnesses and validation](../issues/20261219161736_active-leases-and-durable-reports.md)
- [Measurement commands](../../benchmarks/binding.md#lease-scans-and-recovery)
