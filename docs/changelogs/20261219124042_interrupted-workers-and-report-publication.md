# Prevent repeated work after interruption and preserve complete reports

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep an interrupted worker's remaining paths unavailable to its siblings until all workers stop. Publish each report by replacing the destination only after a complete write. Pass every expected shard explicitly in the coverage job.

## Effects

- Avoid a second execution by a sibling when an interrupted worker already produced an external effect. Preserve explicit retries of reported failures in requeue mode.
- Refuse a missing or empty input set and an output path that aliases an input. Preserve an existing report through file size errors and interruptions before publication.
- Resolve the RSpec adapter's destination at installation time and load the converter when installed directly.
- Gate the CI test result upload on successful conversion. A partial set of producers fails even if unrelated reports are present.
- Reduce temporary objects in canonical row conversion, XML escaping and Markdown rendering. Keep the same exported values.

## Source

- [Failure witnesses, bounded model and measurements](../issues/20261219123314_queue-overlap-and-report-publication.md)
- [Earlier worker and report changes](20261219121635_worker-and-report-outcomes.md)
