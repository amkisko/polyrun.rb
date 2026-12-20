# Preserve lease deadlines and measured timing weights

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep the existing lease and timing fields. Preserve whole-second timestamp readability and use fractional seconds for new claims and heartbeats. Use only observed durations in scheduling. Keep the existing maximum of fragment p95 values.

## Effects

- Wait for the full configured interval before reclaiming a lease. Reject a late acknowledgement or heartbeat after the same worker receives a replacement lease.
- Treat a timing fragment with zero runs as a source of event counts only. Exclude unobserved files from the cost map. Retain observed zero durations.
- Reject invalid counts before replacing a timing report. Keep a representable weighted mean finite when the intermediate sum overflows.
- Normalize each fragment once during merging. Reuse normalized values for ranking and directory resolutions within one cost load. Preserve the plan's path resolution across symbolic links.
- Check recovery with child process exits, compare small schedules with exact optima and measure prediction error on a separate run. See the [reproduction commands](../../benchmarks/binding.md).

## Source

- [Investigation and measurements](../issues/20261219112705_queue-scheduling-and-timing.md)
- [Earlier contract checks](20261219104040_executable-contracts.md)
