# RFC 0013: Polyrun quality contracts

- Type: Standards Track
- Status: Draft
- Created: 2026-12-19
- Author: Anonymous contributor
- Feature Name: core-quality-contract

## Summary

This draft defines how seven proposed Polyrun features share configuration, result codes, resource limits and evidence. All commands, Ruby interfaces, keys and defaults below are proposals. The short labels link to the individual drafts.

## Motivation

A passing run must tell a reviewer what ran. A reproducible failure needs a precise input and a stable reason. A stopped worker, a missing shard and a different benchmark workload each need a distinct diagnostic. These decisions affect every feature.

## Guide-level explanation

Start with the contract for the operation under review.

1. [GEN - Property generators](0014-gen-property-generators.md) selects inputs and counts valid executions.
2. [REPLAY - Seed replay](0015-replay-seed-replay.md) reproduces the original case or a retained reduction.
3. [SHRINK - Counterexample shrinking](0016-shrink-counterexamples.md) reduces a stable failure without changing its cause.
4. [STATE - Stateful testing](0017-state-model-testing.md) checks command sequences against a model.
5. [FAULT - Fault injection](0018-fault-injection.md) exercises recovery at declared boundaries.
6. [MUT - Mutation coverage](0019-mut-mutation-coverage.md) accounts for planned source changes across workers.
7. [HISTORY - Pressure regression history](0020-history-pressure-regressions.md) compares equivalent workloads against a selected baseline.

A consumer can adopt MUT or HISTORY independently. For generated cases ship GEN and REPLAY together, then SHRINK, STATE and FAULT. The following example enables checks only in one explicitly selected suite.

See the [implemented subset](../docs/QUALITY.md#property-checks) and [conformance work](../docs/issues/20261219231513_quality-contracts-and-replay.md) before using any proposed command.

```yaml
suites:
  checks:
    quality:
      property:
        enabled: true
        files: [test/stack_properties.rb]
        cases: 100
        shrink: {enabled: true, max_attempts: 200}
```

```sh
polyrun --suite checks validate
polyrun --suite checks config quality.property
polyrun --suite checks property run --id stack_size --seed 42
```

## Reference-level explanation

### Interpretation and compatibility

The uppercase terms MUST, MUST NOT, SHOULD, SHOULD NOT and MAY have the meanings in [BCP 14](https://www.rfc-editor.org/rfc/rfc8174.html). Each feature's reference section, security requirements and conformance cases are normative. Examples are illustrative unless identified as test vectors.

Implementations MUST extend the existing suite resolver, worker control, mutation execution and pressure measurements where applicable. Existing invocations, legacy report formats, coverage gates and default worker startup MUST retain their behavior. A feature MUST NOT run because a related feature is enabled. No service, database, external test engine or network access is required by the core. User tests can have their own declared dependencies.

Resolve explicit CLI values, existing applicable environment settings, suite-merged feature settings, applicable root defaults and built-ins in descending precedence. Maps merge recursively. Arrays replace. New options have no implicit environment aliases. Reject duplicate keys, unknown fields, wrong types, malformed paths and incompatible options before loading test code. Configuration inspection MUST NOT execute test code.

An enabled feature or its invocation-specific --enable is required. --no-enable wins. Disabled explicit invocations return INVALID with reason disabled. Property replay uses the property switch. FAULT requires its own additional permission. Direct Ruby calls require explicit settings and pass through the same validation. All paths are relative to the resolved root. CLI examples outside this document assume the named features and example files are configured.

### Outcomes

- PASS (exit 0) means the complete requested operation satisfied its contract. A successful record or merge alone makes no assertion about a later gate.
- FAIL (exit 1) means a reproducible property violation or a complete quality gate that missed a declared threshold.
- INVALID (exit 2) means invalid selection, input, configuration, schema or incompatible evidence. Do not start the workload on a failed preflight.
- INCOMPLETE (exit 3) means the requested verdict lacks evidence, including unstable failures, unaccounted work, resource exhaustion or cleanup failure. A caught interruption MUST stop dispatch, terminate managed children and preserve this status when possible. A missing terminal report is incomplete to a collector.

A violation MUST be confirmed once on a fresh fixture with identical input and the same failure identity before it is called reproducible. A pass, different failure or infrastructure error on confirmation is INCOMPLETE. Count confirmations separately. For combined results prefer INVALID, INCOMPLETE, FAIL, PASS in that order. Preserve known failures in a partial report. Stop-on-first-failure MAY end a property search after confirmation. Report unrun cases and never label that search exhaustive.

Confirmation applies to property runs, including their stateful and fault variants. MUT and HISTORY evaluate recorded evidence once. Their own completeness rules determine whether a verdict is possible. A failure during an optional reduction cannot erase the original confirmed violation.

### Reports and bounds

New commands MUST emit one UTF-8 JSON object on stdout and MAY also write it with --output PATH. Diagnostics go to stderr. Existing commands retain their existing stdout contract. New reports have the following required fields. This is a reduced example of a successful generation report for one case.

```json
{"schema":"polyrun.quality/1","operation":"property.run","status":"PASS","reason":"ok","counts":{"planned":1,"executed":1,"passed":1,"failed":0,"discarded":0,"unrun":0,"confirmations":0},"data":{"id":"stack_size","seed":"42","algorithm":"draw.1"}}
```

The operation names are property.run, property.replay, mutation.plan, mutation.merge, mutation.gate, pressure.record and pressure.compare. Nested feature evidence goes in data. Counts are nonnegative integers in the units of the operation. Reports MUST expose the effective limits when a bound is reached. The reason is a stable lowercase ASCII code. Readers MUST reject unknown major schemas and unknown verdicts. Additional report fields MAY be ignored. Execution inputs have closed schemas. No NaN, infinity, duplicate JSON names or deserialization of executable objects is permitted.

The envelope fields schema, operation, status, reason, counts and data are mandatory. counts and data are objects, possibly empty for preflight errors. A single property uses data directly. For several properties data.properties is an ordered array of these same per-property objects, each with its own status, reason and counts. Evidence consumers validate the outer operation and schema before reading a nested payload. In particular, --inventory consumes a successful mutation.plan report with data.inventory. --fragment writes a standalone fragment, independent of the legacy mutate report. A pressure input or retained case is likewise a standalone document.

For CI collection use a fresh, empty output directory per invocation or provide --run-id with a public symbolic label unique to that invocation. In the latter mode echo run_id in the envelope and require consumers to match it. A mutation inventory has its own run_id shared across that plan's fragments. A report parser MUST NOT infer success from the existence of an output file. Check both exit status and the matching terminal report. If stdout cannot carry a bounded terminal report, exit 3.

A symbolic ID matches `[a-z][a-z0-9_]{0,63}` over the entire string. Decimal strings use ASCII digits without leading zeros except "0". Whenever a content digest is required, use lowercase hexadecimal SHA-256 over [canonical JSON](https://www.rfc-editor.org/rfc/rfc8785.html) or the explicitly specified raw bytes. Binary floats MUST NOT appear in identity fields. Keep JSON integers within ±(2^53 - 1). Use decimal strings for larger nonnegative counters where explicitly defined.

Defaults per operation are 1 worker, 60 seconds per child, 600 seconds total, 1 MiB captured output per child, 16 MiB per artifact and 64 levels of JSON nesting. These are proposed limits for new operations. Existing stricter safety limits apply. Validate positive bounds before allocation. Use monotonic time for deadlines. Bound bytes while reading, before parsing or buffering. A required report that cannot be published yields INCOMPLETE. Optional minimization has the exception in SHRINK.

Use a separate property switch even when quality.enabled is true. An explicit disable takes precedence over every enable flag. Treat a capability outside the implemented profile as INVALID before dispatch. Include the seed in a terminal report even on a supervised child failure when known. A worker transport failure is INCOMPLETE.

## Security considerations

Treat test code as trusted executable input. A process copy does not isolate a host. Never load code, choose a command or obtain a path from recorded evidence. Resolve registered IDs in the current trusted configuration. Refuse absolute artifact paths, traversal, symlink escapes, special files and writes through links. Create private files with exclusive temporary names under the destination directory, flush and publish atomically. For fresh paths an exclusive hard link can publish a complete file without replacing a competing writer. Reject conflicting writers or serialize them. An interrupted write MUST preserve the previous complete artifact. Collectors MUST bind artifacts to the requested run and reject stale substitutions.

Reports MUST omit raw values, source excerpts, commands, environment contents, stack traces, host details, user identifiers and child streams by default. Allow only deliberately public symbolic labels and bounded numeric evidence. Private replay material uses REPLAY's separate opt-in. Disable automatic uploads, telemetry and cross-run tracking. Documentation and conformance fixtures MUST use synthetic data.

## Conformance

A conforming implementation MUST pass the cases in each claimed draft. Test disabled-by-default behavior, suite isolation, invalid settings before callbacks, output exhaustion, interrupted writes, stale reports and serial versus parallel verdicts. Capture the fixture, exact command, expected status and observed counts for each run. Run compatibility checks with all new features disabled. A missing capability MUST produce an explicit diagnostic.

## Registrar

Proposed namespaces are quality.property, quality.faults, quality.history and mutation.coverage. Proposed verbs are property, mutation and pressure. The existing mutate verb remains separate.

## Drawbacks

Confirmation adds work. Strict compatibility checks require explicit baseline maintenance. Bounded reports need deliberate artifact management for large suites.

## Rationale and alternatives

Independent plugins could each choose their own error codes and replay formats. A shared contract lets a single CI consumer distinguish a failed check from an unmeasured one.

## Prior art

[BCP 14](https://www.rfc-editor.org/rfc/rfc2119.html) supplies the requirement vocabulary. [JSON canonicalization](https://www.rfc-editor.org/rfc/rfc8785.html) defines a portable representation for fingerprints.

## Unresolved questions

Which additional runtime and workload combinations pass the resource and replay qualification suite? Until measured, the limits are proposed upper bounds.
