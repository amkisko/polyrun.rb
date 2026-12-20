# RFC 0020: Pressure regression history

- Type: Standards Track
- Status: Draft
- Created: 2026-12-19
- Author: Anonymous contributor
- Feature Name: history-pressure-regressions
- Requires: [CORE](0013-core-quality-contract.md)

## Summary

Retain bounded, comparable measurements for a declared workload. Compare a candidate with a pinned baseline using explicit metrics and budgets, and preserve the decision independently of later runs.

## Motivation

A single fast sample can hide a regression. A change in the input, measurement scope or machine class can create an apparent improvement. Automatically moving the baseline after each run permits gradual drift.

## Guide-level explanation

Use the existing Pressure measurement facilities to produce samples. Translate them into the input contract below with a trusted local adapter. A suite owner selects the accepted baseline and configures the budgets.

```yaml
quality:
  history:
    enabled: true
    directory: tmp/pressure
    series:
      stack_push:
        samples: 5
        warmups: 1
        iterations: 7
        metrics:
          wall_ns:
            direction: lower
            scope: stage
            statistic: p95
            relative_bp: 1000
            absolute: 12000000
```

```sh
polyrun pressure record --series stack_push --input reference.json --id reference
polyrun pressure record --series stack_push --input candidate.json --id candidate
polyrun pressure compare --series stack_push --baseline reference --candidate candidate
```

These examples permit up to 10 percent slower wall time and at most 12 ms for the declared statistic. Both conditions must hold. The comparison never advances the baseline.

## Reference-level explanation

### Workload and sample identity

Each series MUST declare a stable public ID, metrics and a measurement protocol. Each input of schema polyrun.pressure/1 contains series, revision, context, warmups_completed and samples. revision identifies the measured implementation. context includes fixture_revision, workload_revision, load, unit, operations_per_iteration, concurrency, runtime, runner_class, instrumentation_revision, clock, isolation, cache_state and collection_mode. Use public symbolic labels and bounded integers. For a load ladder use one series per load. No device serial, hostname, account name, raw path or timestamp participates in comparison.

Each sample contains index, correct and metrics. Index is zero-based and unique. correct is the caller's Boolean verification of the full expected work. Each configured metric supplies an ordered list of integer observations. Use explicit base units such as wall_ns, cpu_ns, rss_bytes, allocations, reads or operations_per_second. Negative, fractional, malformed and non-finite observations are invalid. Keep zeros. Missing observations make the evidence incomplete. Never impute zero for an absent measurement.

The series and revision fields are symbolic IDs. In context, load, operations_per_iteration and concurrency are positive integers. Other context fields are symbolic labels. The initial metric names are limited to the six units above. Bind every input to the declared metric definitions with protocol_digest. Order metrics by ASCII name. Encode threshold products beyond the safe integer range as unsigned decimal strings. The following is one sample within the guide's five-sample input, with times expressed in nanoseconds.

```json
{"index":0,"correct":true,"metrics":{"wall_ns":[8100000,8200000,8500000,8100000,8400000,8200000,8600000]}}
```

The trusted adapter MUST identify the original measurement scope when creating the digest. Reject a digest that differs from the selected series protocol. Emit data.record_id, data.content_digest and data.protocol_digest on success. A stored record consists of the normalized input, record_id and content_digest computed over the normalized input, including its revision. Sort samples by index and preserve within-sample order.

Declare direction (lower or higher), scope (stage, process, child, orchestrator or server) and statistic (p95, median, max or total) per metric. Require exactly iterations observations per sample for p95, median and max. A total is one measurement for the whole sample. A process peak cannot be reported as a stage peak. CPU counters and elapsed time remain separate. A suite adapter MUST document all conversions and their precision. Do not compare different timer or accounting methods. Measure elapsed intervals with a monotonic clock.

Default warmups = 1, samples = 5 and iterations = 7. Require at least one excluded warmup, an odd sample count from 5 through 101, and 1..10000 iterations. Check warmups_completed and every sample index. Reject duplicate indices. Unfinished runs, missing data or failed correctness checks MUST NOT become eligible baselines. An explicitly false correctness check yields FAIL with reason incorrect_workload and no speed verdict. A collection failure takes precedence as INCOMPLETE. Keep diagnostic records separate from eligible observations.

### Compatibility and computation

Bind a protocol digest to series, context, warmup count, sample count, iteration count and the ordered metric definitions including units, direction, scope and statistic. Exclude revision, record ID, time, budgets and measurements. Require equality of protocol digests and distinct record IDs for comparison. On mismatch return INVALID with reason incompatible_series and report the changed field names. Moving a series to a new protocol begins a separate history.

For each eligible sample sort observations ascending and take zero-based index floor((n - 1) × q + 0.5) with exact q = 95/100 for p95 or 1/2 for median. max takes the last value. total uses its sole value. Publish the sample statistics, their median, minimum, maximum and median absolute deviation. Seven observations make this p95 the maximum. Label it a sample statistic. No inference about a population tail or statistical significance is implied.

Let B and C be the medians of the baseline and candidate sample statistics. Each metric requires a relative_bp allowance, an absolute bound or both. relative_bp is an integer from 0 to 10000. absolute is a nonnegative integer in the metric's unit. Evaluate all configured conditions with exact integers.

- For lower, require C ≤ absolute and 10000 × C ≤ (10000 + relative_bp) × B when configured.
- For higher, require C ≥ absolute and 10000 × C ≥ (10000 - relative_bp) × B when configured.
- At B = 0, omit the percentage delta. For lower the relative rule permits only C = 0. For higher require an absolute floor or return INCOMPLETE with reason zero_reference.
- A value equal to its limit passes. Never round a limit before deciding. A missed condition on any required metric returns FAIL with reason regression. Missing required evidence prevents a passing verdict.

Report data with series, baseline_id, candidate_id, protocol_digest, policy_digest, per-metric summaries, signed differences, exact threshold operands, condition verdicts and overall failures. The policy digest binds the declared budgets. Report counts in samples per side. Compare returns the same verdict for the same two immutable inputs and policy even after additional records arrive.

### Storage and lifecycle

Record normalized samples, protocol, record ID and content digest together under the configured directory. Verify digests on read. A repeated ID with the same canonical payload is idempotent. Reject a conflicting ID. Use the CORE write protocol under a series lock. A lost lock or interrupted commit MUST leave either the entire previous state or the entire new state readable. If a derived index is lost, rebuild it from bounded complete records in the series directory.

Baseline IDs MUST be explicit in the command or version-controlled suite configuration. Never select the fastest, newest or last passing record implicitly. Persist comparison reports separately with --output. Require deliberate review to change a pinned baseline or policy. Trend views may summarize only compatible records and MUST expose omitted records and the reason. A trend cannot change a verdict.

Default storage limits per series are 100 records and 64 MiB total, in addition to the CORE per-file bound. Refuse a write beyond either limit with INCOMPLETE and reason history_full. No automatic deletion or baseline promotion. Provide a documented local archive procedure that retains pinned records and comparison inputs. A missing referenced record yields INCOMPLETE, never an implicit new baseline.

Keep paired comparisons and mandatory noise policy outside this contract. The initial comparison reports the two independent distributions. A paired experiment must retain pairing and order separately and must not claim a paired inference from this comparison.

## Security considerations

No automatic telemetry or remote storage. Accept numeric observations and allowlisted public labels only. Validate record IDs before resolution. Never execute benchmark commands from a history file. Keep measurements local unless the operator deliberately exports a reviewed report.

## Conformance

- With sorted observations [1, 2, 3, 4, 5, 6, 9] require p95 = 9. With sample statistics [8, 9, 10, 11, 90] require median 10 and median absolute deviation 1.
- With B = 100 and relative_bp = 1000, lower passes at 110 and fails at 111. Higher passes at 90 and fails at 89. An absolute ceiling of 105 rejects 110 independently.
- Exercise a zero baseline, missing sample, wrong result, duplicate index, mismatched operation count and changed scope. None may produce a false pass.
- Record two concurrent writes to one ID. Equal payloads converge. Different payloads yield one winner and one conflict. Verify bounded recovery after an interrupted commit and after index loss.

## Registrar

Reserve quality.history, pressure record, pressure compare, --series, --baseline, --candidate and polyrun.pressure/1.

## Drawbacks

Strict matching limits reuse across runtime changes. Fixed sample budgets can miss noisy regressions. Keeping raw observations costs space.

## Rationale and alternatives

Explicit ceilings catch unacceptable absolute cost. A fixed baseline also detects relative drift. Rolling averages can absorb repeated regressions. A later proposal can add confidence intervals for workloads with enough independent measurements.

## Prior art

[BenchmarkDotNet](https://benchmarkdotnet.org/articles/overview.html) provides a precedent for structured benchmark runs and reports. The rank follows the nearest-index choice in `Polyrun::Benchmark::Pressure::Cooker.percentile`. HISTORY uses exact integers. The [exporter documentation](https://benchmarkdotnet.org/articles/configs/exporters.html) describes result formats.

## Unresolved questions

Which repeated workloads have enough observations to justify a separate paired estimator?
