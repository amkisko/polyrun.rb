# RFC 0014: Deterministic property generators

- Type: Standards Track
- Status: Draft
- Created: 2026-12-19
- Author: Anonymous contributor
- Feature Name: gen-property-generators
- Requires: [CORE](0013-core-quality-contract.md), [REPLAY](0015-replay-seed-replay.md)

## Summary

Generate a bounded stream of typed examples for a named Ruby property. A passing result requires the requested number of valid cases and records the domain and stopping condition.

## Motivation

Examples often miss empty collections, duplicate keys and boundary values. A random loop can silently pass after rejecting nearly every input. An explicit domain, deterministic draws and a completion rule make such gaps visible.

## Guide-level explanation

Register one property in a trusted file selected by quality.property.files.

```ruby
require "polyrun/property"

g = Polyrun::Property
g.check(:stack_size, input: g.integer(min: 0, max: 10)) do |size, check|
  stack = Array.new(size, 0)
  stack.push(1)
  check.assert(:one_more, stack.size == size + 1)
end
```

```sh
polyrun property run --id stack_size --seed 42 --cases 100
```

With this seed the first generated size is 6. Register explicit boundary examples with examples: [0, 10] when both must run regardless of the seed.

## Reference-level explanation

### Discovery and value domain

The runner MUST load the explicit files once per isolated worker in sorted relative path order. Registration records a definition only. Duplicate IDs, no selected property, an unknown --id or an empty file list are INVALID. Omitting --id selects all registered IDs in ascending ASCII order. Each property receives its own budget. Selectors MUST NOT evaluate arbitrary Ruby.

Built-ins return immutable descriptors. Every generated value MUST be fresh, JSON-representable and free of shared mutable references. The runner retains an independent canonical copy before invoking the property. Define these constructors on Polyrun::Property.

- integer(min:, max:) accepts inclusive safe integer endpoints with min ≤ max. Draw min + pick(max - min + 1).
- boolean draws pick(2), mapping zero to false.
- constant(value) deep-copies a valid JSON value without consuming a draw. Only null, booleans, safe integers, UTF-8 strings, arrays and string-keyed objects are supported.
- elements(values) selects by pick(length) from a nonempty ordered array. Repeated entries increase weight.
- text(alphabet:, min:, max:) accepts a nonempty ordered sequence of distinct Unicode scalar values. Draw the inclusive length then one alphabet index per scalar. Preserve bytes without normalization.
- array(of:, min:, max:) draws the inclusive length, then elements left to right. Duplicates are allowed.
- tuple(*generators) evaluates its nonempty list in declaration order. record(fields) evaluates a nonempty mapping of symbolic string keys in ASCII order.
- one_of(*generators) selects one branch uniformly by index, then draws only that branch. Keep branch provenance privately for shrinking.
- A registered custom generator declares a symbolic name, revision, parameters, a draw callback receiving the bounded pick primitive, a domain predicate and optionally a reduction callback. Its full identity participates in replay. Out-of-domain output is INCOMPLETE with reason generator_contract. No callback may depend on ambient randomness, time or worker position.

Length bounds MUST be integers in 0..4096. Reject cyclic descriptions and nested descriptors deeper than 32 before execution. Default per-case limits are 4096 value nodes, 65536 canonical UTF-8 bytes and 16384 random words, including rejected words. Check incrementally. Exhaustion is INCOMPLETE, never a silently clipped value. Restrict explicit examples to one unambiguous descriptor branch or require explicit branch provenance.

### Scheduling and results

Run the ordered explicit examples first. They MUST satisfy the declared domain, cannot be discarded and do not consume generated case indices. Then attempt consecutive zero-based indices under REPLAY. The default cases is 100 accepted generated cases per ID, with maximum 100000. max_discards defaults to 100. Reject negative budgets and cases = 0. An assumption rejected through check.assume(false) before the first assertion consumes one index and no accepted case. The first discard over the limit yields INCOMPLETE with reason discard_limit. An assumption after an assertion is a contract error.

check.assert(label, predicate) requires a symbolic label and a Boolean. A false result records the first failure. A normal return with no assertions, non-Boolean predicate, failed fixture setup or teardown, or invalid callback result is INCOMPLETE. Treat unexpected exceptions as infrastructure errors unless declared through the property's explicit expected failure classifier. Record a stable class label, never the message. An assertion or declared exception is a candidate violation under CORE.

Create fresh state and release it in ensure for every attempt, confirmation and reduction. The isolated fixture must restore mutable external state or reject the test configuration. Framework adapters MUST preserve skipped, pending and errored states as incomplete and MUST reject empty test selection. A success with an empty assertion set is forbidden.

Use deterministic commitment order (property ID, explicit before generated, then index) regardless of worker completion. Discard speculative results after the first committed failure or requested count. Speculation requires isolated fixtures. A worker loss in required work makes the result incomplete. Disallow parallel speculation with shared state.

In counts, planned is explicit examples plus cases. executed counts accepted attempts with a verdict, passed + failed = executed, unrun = planned - executed. Count discards, confirmations and reductions separately. Aggregate by summation and return per-property evidence when multiple IDs are selected. Include a replay reference for each failure and the descriptor digest for declared public definitions. A pass describes the sampled domain. It MUST NOT assert exhaustive coverage.

Defer dates and decimals. Use records with explicit units. The first generated index is always zero. Explicit examples run in declaration order. Count an unstable confirmation as one unrun slot, one confirmation and zero accepted verdicts for that slot. A discarded explicit example is INCOMPLETE. Treat non-Boolean assumptions as contract errors.

## Security considerations

CORE bounds apply to generated structures, custom callbacks and diagnostics. Pass labels and case indices to reporters. Generated values may enter only the explicitly enabled private evidence channel.

## Conformance

- With the example above, index 0 yields 6. With cases 1 and two explicit examples, planned and passed both equal 3.
- For min = max = 4, every generated integer equals 4. Inverted bounds and an empty elements list fail before execution.
- With max_discards = 2 and a permanently false assumption, the third rejection yields INCOMPLETE with zero accepted cases.
- An empty block cannot pass. Changing a generated array within a test MUST leave the input used for confirmation unchanged.
- Complete the same 100 indices with one and four workers. Compare ordered input digests inside the test fixture and confirm equal selected failures.

## Registrar

Reserve property run, quality.property.files, cases, max_discards, max_nodes, max_value_bytes and max_words within that feature. Reserve Polyrun::Property.check and the constructors above.

## Drawbacks

A restricted value model needs explicit adapters for domain objects. Uniform sampling alone can miss rare combinations. Users must label important boundaries explicitly.

## Rationale and alternatives

Explicit constructors expose generation order and limits. Inferring domains from method signatures cannot express business constraints. Arbitrary filter chains can consume unbounded work.

## Prior art

[Hypothesis strategies](https://hypothesis.readthedocs.io/en/latest/reference/strategies.html) illustrate composable input descriptions and bounded collections.

## Unresolved questions

Which application domains require a standard codec in addition to integer and record composition?
