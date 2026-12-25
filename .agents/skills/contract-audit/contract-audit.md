# Check each contract clause

## Identify each claim

Find the governing text and its version. Split it into independently checkable clauses. For each clause, record the location, statement, domain and quantifiers. Preserve obligations, permissions, prohibitions, units, preconditions and exceptions.

If sources disagree or the text permits several readings, show the alternatives and identify the decision needed to distinguish them. If the requirement is missing, report that gap. Do not infer the intended rule from the implementation under review.

Classify each claim as a theorem, model consequence, implementation contract, simulation estimate, empirical estimate, empirical unknown or documentary claim.

Distinguish an identity from equality of solution sets and one-way implication. For every rewritten condition, show both sides, the domain and which directions hold. Record the statement and hypotheses of each standard or theorem used as support. Check where those hypotheses hold.

## Compare the text with the formalization

Map the terms in each clause to the program's values, states and operations. Identify the corresponding type, predicate, assertion, executable model or theorem when one exists. If there is no separate formalization, compare the clause directly with the code and checks. A formalization review can stop at the model when no product implementation is in scope.

Check both directions. Can the encoded rule accept behavior the text forbids? Can it reject behavior the text permits? Distinguish an exact translation from a deliberate refinement that chooses one permitted behavior. Check for missing cases, stronger preconditions, weaker postconditions, changed quantifiers and assumptions that make the premise impossible. Show a distinguishing input or execution trace when possible.

For example, a requirement that every label be distinct rules out `[A, B, A]`. A check comparing only adjacent labels accepts it. Even an exhaustive comparison of code and tests that both use the adjacent rule misses this discrepancy.

## Trace the implementation

Follow callers from the published entry point through the authoritative operation to the observable result. Inspect the types, tests and fixtures. For state changes, compare initial state, permitted transitions, resulting state and side effects on success and failure. Check who must establish each precondition and whether all callers do so.

Name one authoritative implementation per invariant and cite the evidence for that choice. If several paths compete or no implementation exists, report the gap. Track independent checks separately from duplicated production logic.

For a calculation, trace defaults, unit conversions and rounding. Record whether each step uses exact integers or rationals, decimals, floating point, saturating or wrapping integers, or an external library. Identify the library operation and its guarantees when relevant. For an exact claim computed in floating point, report the stated tolerance and where it applies. Flag a missing tolerance. Never invent one or present approximate agreement as proof of equality.

## Determine what the checks cover

Inspect which checks the repository registers, which actually run and what they assert. A Boolean table certifies only its registered rows. A numeric example cannot establish a quantified claim. Test or solver order cannot establish uniqueness.

For each layer the contract needs, record whether it exists and what it covers. Explain why any missing layer matters. Omit irrelevant layers.

- Written derivation with explicit hypotheses.
- Machine-checked proof or type-level invariant and its scope.
- Exhaustive finite enumeration with domain bounds and a frozen result.
- Independent second implementation that does not import the first.
- Comparison with a neighboring engine in the same tree. Identify any shared logic.
- Witness, counterexample or negative case.
- Existing property, fuzz or boundary test.
- Comparison with an external reference under a stated common contract.
- Surface check that the CLI, API or UI invokes the tested function.

## Reproduce and challenge the result

Run the repository's safe reproduction commands when available. Prefer its documented commands. Use an isolated copy or temporary output for checks that write files. If a check cannot run safely, record the reason and the evidence still needed. The review requires no new dependencies. Any proposal to add a property testing library falls under `dependency-policy`.

For a freeze, regenerate the result from its producer and compare it with the recorded artifact. Never hand-edit a freeze to obtain a match. For two implementations, run both on the same inputs under the same assumptions and compare outputs.

Seek contrary cases at domain edges, on invalid inputs and wherever the implementations disagree. Preserve a reproducing input and the expected and observed results.

Run the checker for any machine-checked proof. Record the exact statement proved, trusted facts, assumptions and any admitted obligations. Identify whether the proof covers an abstract model, the implementation or a relation between them. For bounded checks, record the bounds. A timeout, unevaluated expression or failed solver check stays unresolved until a counterexample or a closed proof settles the claim.

Agreement between implementations establishes agreement on the cases compared. Shared assumptions can still be wrong. Separate evidence about the model from empirical validation against observations.

## Report

Lead with blocking mismatches. Give each clause a short list covering the following points.

- Location, kind, statement, domain and quantifiers.
- Encoded rule and any difference from the text.
- Authoritative implementation path, arithmetic when relevant and published surface.
- Required check layers, checks that ran, commands and results, including any freeze, proof or witness.
- Separate outcomes for fidelity to the text, implementation behavior and check coverage. State what passing assertions certify and what remains outside their scope. Mark out-of-scope comparisons explicitly.

Use the `claims-audit` outcomes `supported`, `partially supported`, `unsupported`, `outdated`, `contested` or `unverifiable`. Use `unresolved` when a solver or missing runtime prevents a conclusion.

Within the requested scope, list contracts without implementations, implementations without stated contracts, duplicated invariants and freezes that cannot be reproduced.

Return findings in the requested channel. When authorized to record durable findings, use `docs/issues` per `docs-conventions`.
