# RFC 0015: Seed replay and case retention

- Type: Standards Track
- Status: Draft
- Created: 2026-12-19
- Author: Anonymous contributor
- Feature Name: replay-seed-replay
- Requires: [CORE](0013-core-quality-contract.md)
- Relates: [GEN](0014-gen-property-generators.md), [SHRINK](0016-shrink-counterexamples.md)

## Summary

Recreate a selected case independently of execution order. Distinguish regeneration from a seed, verification against the original failure, and testing a retained counterexample against changed code.

## Motivation

The initial seed alone cannot specify a failure after the generator, its constraints or the workload changes. Storing all test inputs indefinitely would expose data and make replay costly.

## Guide-level explanation

```sh
polyrun property run --id stack_size --seed 42 --cases 100
polyrun property replay --id stack_size --seed 42 --index 0
polyrun property replay --report run.json --id stack_size --mode verify
polyrun property replay --case reduced.json --mode regression
```

The second command regenerates one input using current definitions. The third checks a recorded failure under the original declared conditions. The last checks whether a previously failing input now passes.

## Reference-level explanation

### Deterministic draws

A seed is an unsigned 64-bit integer rendered as a decimal string. Generate one from the host random source when absent and record it before scheduling. Reject signs, overflow and alternate spellings. Seeds are public test parameters. Never derive them from real data or use this test generator for credentials.

For algorithm draw.1, the words of one case are indexed by j starting at zero. Construct the exact UTF-8 bytes `polyrun.draw.1|SEED|ID|INDEX|J` with the four placeholders replaced by the seed, symbolic property ID and decimal zero-based indices. Include no whitespace or final newline. Compute SHA-256. Interpret the first eight bytes as an unsigned big-endian integer. Increment j for every word consumed. Reset j at each case. Explicit examples consume no words.

For pick(n), require 1 ≤ n ≤ 2^64. Set limit = 2^64 - (2^64 mod n). Draw until word < limit, then return word mod n. Even pick(1) consumes a word. Keep the same word limit during replay. Worker, shard, clock, process and previous discard count MUST NOT enter the function.

```ruby
require "digest"
words = 4.times.map do |j|
  Digest::SHA256.hexdigest("polyrun.draw.1|42|stack_size|0|#{j}")[0, 16]
end
abort unless words == %w[68038d0955bcdc7a 2bf6595ced816952 1a84f5273fe364d8 05da7affef63740c]
abort unless words.map { |s| s.to_i(16) % 11 } == [6, 2, 0, 8]
```

The vector checks consecutive words of case zero. Each independent case starts a new stream.

### Evidence contract

A failure report MUST include data.replay with algorithm, seed, id, kind (generated or example), index, words and failure. Strict verification also requires definition_digest and context_digest. For example inputs, index addresses the explicit list and words is zero. failure contains id, label and kind (assertion or classified_exception), plus a symbolic class for exceptions. A stateful failure also records command and phase. A fault failure additionally records site, action and occurrence. Exclude positions that can change under reduction from failure identity.

Compute definition_digest over the canonical ordered descriptor, examples, generator revisions, assertion revision, model revision and selected fault plan. Bind context_digest to the declared runtime family and release, tool compatibility revision, workload revision, fixture revision, locale, time zone and semantic settings. Require explicit public revision labels or digests of public test definitions. Missing declarations make strict verification unavailable. Exclude output paths, workers and timing noise. Never digest secret values into public evidence. Callers must explicitly control external state, clocks and other random sources for deterministic behavior.

The default report permits regeneration with trusted definitions. Private retention requires quality.property.retain_cases = true and a private case_dir. A polyrun.case/1 object contains schema, replay, variant (original or reduced), value, choices and digest. choices contains the ordered branch indices needed to resolve ambiguous values. digest covers the other fields. For STATE, value is the command trace. For FAULT, include the selected schedule in the private value. Reject unsupported fields, invalid Unicode, inconsistent domain membership and excessive sizes before invoking the subject. Artifacts are data. Never load a Ruby object, module, filename or command from them.

### Selection and verdicts

Exactly one input source is permitted. Regeneration requires --id, --seed and exactly one of --index or --example-index and uses the ordinary single-case outcome. A report selects its recorded ID and original case. A retained case selects its embedded ID and variant. Reject conflicting selectors, missing definitions, incomplete evidence or unsupported algorithms as INVALID. Never fall back to a newly generated case. Replaying a discarded input yields INCOMPLETE. Disable shrinking during replay.

- verify is the default for evidence. Require matching definition and context, regenerate the original or load the chosen retained value, then run twice from fresh state. For regenerated inputs require matching words consumed. Matching failures return FAIL with reason reproduced. Two passes return INCOMPLETE with reason not_reproduced. Different failures or inconsistent runs return INCOMPLETE with reason diverged.
- regression requires a retained case. Permit a different workload revision and record the change. Validate the value against the current domain and require the same algorithm, model contract, fixture contract and failure labels. Reject incompatible replay settings. Two passes yield PASS with reason fixed. The same failure twice yields FAIL. Another stable failure yields FAIL with reason different_failure. Mixed outcomes yield INCOMPLETE.

Record variant, old and new public revisions, replay mode and observed identity when available. CORE confirmation is the second execution. Do not retry until agreement. A matched input does not guarantee identical process scheduling.

Supply public revision labels in quality.property.revisions under workload, fixture and assertion. Use symbolic IDs. The runner obtains its own compatibility revision, runtime and effective semantic settings from the trusted process. Store these public context fields alongside their digests in data.replay to permit a field-by-field comparison. A property without complete revision declarations may run and regenerate by seed. It MUST mark strict verification unavailable with reason undeclared_revision. Strict replay and private retention require complete declarations. In regression mode the workload label is the only permitted context difference. A mismatch in the generator or assertion definition requires explicit conversion to a new reviewed example.

Use draw.1 for new writes. Readers must reject unrecognized algorithms and must never reinterpret old seeds under the latest algorithm. For an explicit example use --example-index with --id and --seed instead of --index. Both indices are zero-based. Regeneration always uses current definitions. Until declarations are complete, omit unavailable digests and mark verification unavailable. Only digest declared public definitions.

## Security considerations

Private retention defaults off. Require owner-only access, bounded files and explicit deletion. Never include a private case in a public report or automatic upload. Treat the digest as a corruption check. Only explicitly trusted local suites can provide callbacks. For sensitive domains suppress values even on request through a suite-level denial policy.

## Conformance

Use the vector above, a stub word stream [2^64 - 1, 7] for pick(10) yielding 7 after two draws, and the maximum legal seed. Verify a selected case after reversing worker completion order. Change a generator revision and require INVALID before test execution in verify mode. Modify one retained byte and reject the digest mismatch. Check that regression distinguishes a corrected case from a different failure.

## Registrar

Reserve property replay, --index, --report, --case, --mode, quality.property.retain_cases and quality.property.case_dir. The initial algorithm ID is draw.1.

## Drawbacks

A word digest costs more than a mutable random stream. The guarantee depends on declared revisions and controlled fixtures. Redacted evidence alone cannot recreate arbitrary external input.

## Rationale and alternatives

A per-case stream supports random access without replaying prior tests. Retained values allow regression checks after changes to the subject. Replaying an entire worker stream would couple a failure to unrelated scheduling decisions.

## Prior art

[Hypothesis replay](https://hypothesis.readthedocs.io/en/latest/tutorial/replaying-failures.html) illustrates the distinction between generated failures and permanent examples.

## Unresolved questions

Which migration fixtures are required before dropping a supported replay reader?
