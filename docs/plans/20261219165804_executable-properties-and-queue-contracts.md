# Executable properties and queue contracts

Design-only. Not committed work.

## Participants

Andrei Makarov (@amkisko)

## Decisions

Implement properties as executable Ruby checks against the real Polyrun code. Keep RSpec as the runner. Give each property two callers before any public DSL or `polyrun verify` command exists: the contract specs, and `polyrun mutate` through the existing test command after `--`.

A property names five things: the input domain, the precondition, the operation, the postcondition, and an independent oracle. A finite pass covers the generated or enumerated inputs. Record seed, domain, runtime and the shrunk counterexample. Keep ordinary examples for plumbing, formatting and one-off errors.

Do not add Lean 4, Dafny, Why3, SPARK, TLA+, PropCheck, Rantly or PBT to this repository in the first stages. Those tools show the contract vocabulary. They do not replace a check of `FileStore`, coverage merge, or partition on this tree. A later engine may consume the same property objects. `graph check --prove` stays a command exit status.

Stateful queue checks use observations of committed queue files and public replies. They do not translate Ruby I/O into a proof model. The existing multiset rule remains the queue invariant:

```text
initial = pending + sum(lease.paths for each active lease) + done + quarantined
```

Map the usual contract words onto checks this tree can run:

- `requires` is the documented input domain and the refused cases already tested at the CLI and store boundary.
- `ensures` is the public reply plus the oracle after a successful call.
- `invariant` is a predicate on the observed snapshot after initialization and after every successful operation or completed recovery.
- `old(...)` is a frozen copy of the public status, lease identities and log records taken before the call.
- `modifies` is the set of queue files and public fields allowed to change. A refused acknowledgement must leave the recovered snapshot equal to `old`.
- `decreases` is a termination measure for drain and recovery loops in the model and in bounded process tests: remaining pending occurrences, remaining leased occurrences, or remaining attempts. It is not a proof that an arbitrary worker command terminates.

Mutation, filesystem I/O and process recovery stay in the trusted execution of the real store. Inject interruption at the documented publication points. Compare the reopened snapshot with the model. Do not claim exactly-once command execution or power-loss durability.

A public `Polyrun.property` API or `polyrun verify --engine` command needs a Standards Track RFC before implementation. Until that RFC exists, keep the helpers under `spec/support` and call them from RSpec.

## Next

1. Feasibility check, before a shared helper exists. Run `bundle exec polyrun --suite contracts mutate` and record detections for a dropped occurrence, an ignored pin and an omitted count. After the helper exists, rerun the same mutants. Keep the helper only if it finds an extra fault or replaces duplicated oracle code without losing a detection.
2. Extract one support helper that evaluates a named property, records the seed and domain, and shrinks a failing list, hash or command sequence by deleting elements and retrying. First callers: coverage-count merge, partition occurrence preservation, and the queue history invariant. Write a failing example before changing production code.
3. Point the contracts mutation suite at those examples through the existing `-- bundle exec rspec ...` command. Compare detections with the current contracts suite on the same mutants. Keep broader generation only where it finds an extra fault at a measured cost.
4. Extend the queue helper with `old`, `modifies` and `decreases` on the current `QueueState` explorer and on short `FileStore` histories. Check refused acknowledgements, reopen after interruption, and drain of remaining work. Reuse `spec/support/queue_state.rb` and `spec/support/queue_history.rb`.
5. Add bounded random command sequences only after the exhaustive tiny-input explorer still finishes. Keep exhaustive replay as the oracle for `%w[a b]` and `%w[a a]`.
6. Open an RFC only if a second product caller outside this checkout needs a public property API or verify command. Until then, leave CLI, gemspec runtime dependencies and `docs/QUALITY.md` unchanged.
7. Consider a separate model checker or proof engine only if crash or concurrency sequences become impractical to explore in Ruby, and only with a differential check against MRI on concrete traces.

## Source

- [Earlier hold on Lean and a verify command](20261219165209_property-checks-without-lean.md)
- [Executable mathematical contracts](20261219102146_executable-mathematical-contracts.md)
- [Queue history contract](../../spec/polyrun/queue/history_contract_spec.rb)
- [Queue state explorer](../../spec/support/queue_state.rb)
- [RFC 0010](../../rfcs/0010-graph-and-quality-orchestration.md)
- [Claessen and Hughes, QuickCheck, ICFP 2000](https://dl.acm.org/doi/10.1145/351240.351266)
- [Lean 4 Plausible](https://leanprover-community.github.io/mathlib4_docs/Plausible/Tactic.html)
- [Lean 4 `vcgen`](https://lean-lang.org/doc/reference/latest/The--vcgen--tactic/)
- [Lean 4.35.0 release notes](https://lean-lang.org/doc/reference/latest/releases/v4.35.0/)
- [Dafny specification clauses](https://github.com/dafny-lang/dafny/blob/master/docs/DafnyRef/Specifications.md)
- [Why3 `old` and `writes`](https://why3.org/doc/syntaxref.html)
- [SPARK loop invariants and `Old`](https://docs.adacore.com/spark2014-docs/html/ug/en/source/assertion_pragmas.html)
- [Hypothesis stateful invariants](https://hypothesis.readthedocs.io/en/latest/stateful.html)
- [PBT stateful testing](https://github.com/ohbarye/pbt)
- [Newcombe and colleagues, Use of Formal Methods at Amazon Web Services](https://courses.cs.washington.edu/courses/cse452/23wi/papers/newcombe-et-al-use-of-formal-methods-at-amazon-web-services.pdf)
