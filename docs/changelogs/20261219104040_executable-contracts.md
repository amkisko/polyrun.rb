# Preserve worker results and check recovery before replay

## Participants

Andrei Makarov (@amkisko)

## Decisions

Retain the branch maps produced by the collector and the existing branch record arrays. Workers contributing to the same decision must agree on the representation. Preserve the existing penalty interpretation of positive HRW weights. Keep the queue file format unchanged.

## Effects

- Add branch counts by decision and arm across workers, including separate decisions on the same line. The native merger uses the same map operation as Ruby. Mixing maps and arrays for one file raises an error.
- Apply pins and serial rules consistently when a relative path or pattern begins with `./`. Preserve the path string sent to workers.
- Keep HRW assignments ordered when division by a very small positive weight would overflow. Avoid repeated scoring setup within a path and temporary key-value arrays during JSON conversion.
- Refuse a conflicting ledger before publishing a recovered acknowledgement. Check replayed completion and quarantine paths against the recorded operation. Refuse invalid retry counts. Preserve the interrupted operation for reconciliation.
- Exercise all four areas with [repeatable specs and mutation checks](../../benchmarks/binding.md). The [investigation](../issues/20261219102146_branch-coverage-and-partition-checks.md) contains the reproduction and limits.

## Source

- [Contract design](../plans/20261219102146_executable-mathematical-contracts.md)
- [Earlier release preparation](20261219102349_release-3-2-3.md)
