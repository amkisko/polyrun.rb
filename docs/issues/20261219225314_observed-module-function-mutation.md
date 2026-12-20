# Match observed module functions to mutation subjects

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep the runtime call name in a complete observation. Resolve that name to one indexed definition when `module_function` exposes the same method body. When a singleton definition and an export compete in one file, use the later operation. Reject unresolved and ambiguous cases. Do not rewrite every `.` subject to `#`.

For older releases, select the live definition with an explicit subject. For a bare or named `module_function` copy and no later singleton redefinition, that subject is `Owner#method`. After a later `def self.method`, the live subject is `Owner.method`.

The fix stays in mutation subject selection. Graph identifiers stay as indexed today. Observation continues to record the call that ran.

Replayable generators, a paired-sample distribution API, a compact mutation summary, and a runner adapter for zero executed examples stay outside this issue.

## Effects

### Symptoms and impact before the fix

A complete observation of a `module_function` call records `Owner.method`. Mutation then fails with `unknown mutation subject` before the baseline. Explicit `Owner#method` still mutates the same source body when that body is the live definition.

This blocks the documented observed-selection path for a common Ruby module style. Callers can still mutate those methods with explicit subjects, except when a later singleton redefinition makes `#` select a body the call no longer uses.

The checks ran on 2026-12-19 with the Polyrun 3.2.3 working tree on MRI 4.0.10, arm64 Darwin. The same fixture also ran against installed gems 3.2.0 and 3.2.2. Those gems and tags shared the tested `observe_hook.rb`, `syntax.rb`, `candidates.rb`, and `subjects.rb` blobs.

### Evidence

Primary fixture: a module with a bare `module_function` directive and `def double(value); value * 2; end`. The command loads that file and exits 0 only when `Units.double(3) == 6`. The fixture needs no Rails boot or database.

- `bin/polyrun observe --enable --output calls.json -- ruby check.rb` exited 0. The observation contained one call, subject `Units.double`, `truncated` false, provenance `observed`.
- `bin/polyrun mutate --enable --observed calls.json -- ruby check.rb` printed `mutate: unknown mutation subject: Units.double` and exited 2.
- `bin/polyrun mutate --enable --subject 'Units#double' -- ruby check.rb` exited 0 with 8 mutations, 8 killed, 0 survived. The eight edits are four body replacements, one `*` to `/` operator edit, and three integer literal edits of `2`.
- `bin/polyrun mutate --enable --subject 'Units.double' -- ruby check.rb` printed the same unknown-subject error and exited 2.
- `bin/polyrun graph --enable index --json` indexed that definition as subject `Units#double`, scope `instance`.

The same observe, `--observed`, and `Units#double` results occurred with installed `polyrun` 3.2.0 and 3.2.2.

Named copy `module_function :double` recorded `Named.double`. `--observed` exited 2 with `unknown mutation subject: Named.double`. `--subject 'Named#double'` exited 0 with 8 killed of 8.

`extend self` recorded `Ext#double`. `--observed` exited 0 with 8 killed of 8.

`def self.double` recorded `Sing.double`. `--observed` exited 0 with 8 killed of 8.

A class with both `def double` and `def self.double` recorded `Pair.double` and `Pair#double`. `--subject 'Pair#double'` mutated only the instance body.

A module with `module_function`, `def double`, then `def self.double` recorded `Both.double`. `--observed` exited 0 with 8 killed of 8 on the singleton body. `--subject 'Both#double'` exited 1 with 8 survived of 8, because the check calls `Both.double`.

`docs/QUALITY.md` states that observed selection requires a complete observation. The primary observation was complete and still failed selection.

A command `ruby -e 'exit 0'` produced `BASELINE_OK` and then 6 survived mutations, so mutate exited 1. RSpec 3.13.6 ran an empty example file with `0 examples, 0 failures` and exit 0. Those results show a missing example-count gate. They do not change the module-function subject failure.

Mutation `--output` already writes one result row per executed mutation.

### Cause analysis

The observation hook writes `Owner.method` when `TracePoint#defined_class` is a singleton class and the receiver is a module. `module_function` makes `Units.double` such a call.

Graph and mutation indexing write `Owner#method` for a receiver-less `def`, including a `module_function` body. Candidate selection matches the subject string exactly. `Units.double` therefore matches no indexed method.

`extend self` keeps `defined_class` as the module, so observation already writes `Ext#double` and selection succeeds. An explicit `def self.double` is indexed as `Sing.double`, so selection also succeeds.

A global `.` to `#` rewrite would select `Pair#double` for an observed `Pair.double` and would miss a live singleton redefinition after `module_function`.

### Checkout verification

The [observed selection specs](../../spec/polyrun/quality/observed_functions_spec.rb) now compare mutation IDs against direct selection. Both forms of export initially failed. A second check found seven surviving edits against a superseded singleton when the named export came last. The resolver now considers the export offset. It also treats the observed multiplication operator as one method. A later singleton, `extend self`, a visibility reset, ambiguous bodies and unresolved dynamic copies have separate controls.

A follow-up exposed an older singleton selected after multiple instance definitions and a later export. The resolver rejects competing copies and unresolved conditional or dynamic exports. It keeps a unique singleton declared after all copies in that file. Direct RSpec selection now has a separate [execution check](20261219231513_quality-contracts-and-replay.md#follow-up-audit). Arbitrary commands retain their exit-code contract.

## Next

Recheck the fixture on the release that contains the resolver. Keep explicit subjects in consuming configs until that recheck passes.

## Source

- [Quality commands](../QUALITY.md)
- [RFC 0010](../../rfcs/0010-graph-and-quality-orchestration.md)
- [Observation hook](../../lib/polyrun/quality/observe_hook.rb)
- [Graph syntax subjects](../../lib/polyrun/graph/syntax.rb)
- [Mutation candidate selection](../../lib/polyrun/mutation/candidates.rb)
- [Observed subject loading](../../lib/polyrun/mutation/subjects.rb)
- [Graph and mutation adoption](20261114090000_graph-and-mutation-adoption.md)
