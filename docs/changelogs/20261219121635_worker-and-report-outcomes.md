# Preserve failed queue commands and RSpec suite errors

## Participants

Andrei Makarov (@amkisko)

## Decisions

Treat the primary command as the result of a batch. Use isolated retries to decide which paths can be acknowledged. Keep report conversion success separate from the test outcomes inside the report.

## Effects

- Keep a failed batch visible when every isolated rerun passes. Count primary commands across workers, including the last partial batch. Skip the redundant retry of a failed singleton.
- Collect only the queue's own children. Continue collecting other workers after a recovery error. Require complete queue accounting for success.
- Keep errors outside RSpec examples in XML, CSV and Markdown. Preserve the count in one error per affected input. Reject inconsistent inputs and unmatched patterns before replacing a report.
- Replace invalid XML control characters. Omit unrelated example metadata when exception details are absent.
- Reduce temporary objects during report rendering. Check output and allocations with `ruby -Ilib benchmarks/junit.rb gate`.

## Source

- [Worker and report audit](../issues/20261219120158_worker-and-report-outcomes.md)
- [Ordered RSpec pair](../issues/20261219114347_mathematical-checks-for-batches-and-forecasts.md)
