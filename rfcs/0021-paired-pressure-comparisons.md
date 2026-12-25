# RFC 0021: Paired pressure comparisons

- Type: Standards Track
- Status: Draft
- Created: 2026-12-25
- Author: Anonymous contributor
- Relates: [Independent history](0020-history-pressure-regressions.md)

## Summary

Compare a fixed Ruby workload on two explicitly selected local Git revisions. Preserve order and raw pairs separately from independent history.

## Motivation

A fixed ceiling can allow a repeatable increase. One slow sample can also mislead reviewers.

## Guide-level explanation

Run `polyrun pressure diff --series timing_merge --base origin/main --candidate HEAD --probe benchmarks/timing_probe.rb` with a configured series. Review the JSON evidence before changing any limits.

## Reference-level explanation

Use the quality envelope with operation `pressure.diff`. Require the history switch. Resolve both commits before running trusted Ruby code. Use fresh processes in isolated checkouts on the same host and Ruby. Alternate base first and candidate first. Run the same local probe on each side. Each process must report its checked output digest, context and metrics following the registered protocol. Reject mismatched contexts, wrong answers or incomplete observations before judging cost.

For each metric, retain one statistic per process and the paired differences. Apply the absolute limit to the candidate median. For the relative check, order the signed margins from each pair using exact cross multiplication. Positive means outside budget. Use the minimum and maximum as a conservative interval for the median margin under independent continuous margins with a common median. Its nominal coverage is 1 - 2^(1-n) for n pairs. Each margin is on either side of the common median with probability one half under those assumptions. The two disjoint ways to exclude it each have probability 2^(-n). Report the sample count. An interval crossing the boundary is inconclusive. Equal margins of zero meet the inclusive limit. Never report a speedup from meeting a budget.

Repeat a suspected regression in a fresh batch with reversed starting order. Require the same failing condition in both batches. Disagreement or uncertain evidence yields INCOMPLETE. Record each batch and keep the independent baseline unchanged. Do not select or run commands from stored data.

## Security considerations

Only execute trusted commits and probe files. Keep the same probe path and separate temporary trees even for identical revisions. An optional `--profile PATH` runs each side once more with StackProf after confirmation. Use private exclusive output for frame names, keep failure evidence on profile errors and exclude diagnostics from the measured batches.

## Drawbacks

Fresh processes cost time. Common host drift, ties and dependence can invalidate statistical interpretations. This design makes no family-wide error guarantee.

## Rationale and alternatives

Explicit revisions avoid moving references during the experiment. Keep diagnostic profiling outside the verdict.

## Prior art

[Duel](https://github.com/sferik/duel-ruby/blob/01ac6e1d16a5ca399d8047ded730cd38eadb70a9/docs/how-it-works.md) uses alternating measurements and confirmation. This proposal retains workload checks and absolute budgets.

## Unresolved questions

Which workloads and runners justify blocking pull requests on elapsed time?
