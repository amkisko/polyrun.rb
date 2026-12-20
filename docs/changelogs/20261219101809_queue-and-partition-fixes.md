# Fix queue recovery, isolation, and partition constraints

Keep file-queue progress durable across interruption, keep neighboring queues isolated, and apply current partition pins before a saved assignment.

## Participants

Andrei Makarov (@amkisko)

## Decisions

- Record original pending chunks before a claim, treat lease publication as the commit point, and restore earlier interruptions.
- Publish acknowledgement and reclaim outcomes, including log offsets, under the same lock, and apply only the missing suffix of a matching log record.
- Check current pins and serial rules before a saved placement. Resolve relative names for absolute locators and reject unusable constraint files.
- Enumerate queue chunk filenames relative to the literal directory so a queue name with pattern syntax cannot consume a neighboring queue.
- Validate and subtract occurrence counts for repeated paths.

## Effects

- After an interrupted partial acknowledgement, completed paths stay counted once.
- A worker reclaim leaves the remaining leases intact.
- A lost claim reply leaves one published lease for normal reclaim.
- `run[1]` claims only its own work when `run1` sits beside it.
- One acknowledgement cannot complete two copies of a repeated path.
- Initialization refuses remnants of a failed queue.
- A missing or malformed constraints file stops `polyrun plan` instead of allowing an unconstrained plan.
- Equal file weights sort by ascending path in partition reports.

## Source

- `docs/issues/20261218052933_queue-and-partition-audit.md`
- `lib/polyrun/queue/file_store.rb`
- `lib/polyrun/queue/file_store_intent.rb`
- `lib/polyrun/queue/file_store_pending.rb`
- `lib/polyrun/partition/constraints.rb`
- `lib/polyrun/partition/plan.rb`
- `lib/polyrun/cli/helpers.rb`
