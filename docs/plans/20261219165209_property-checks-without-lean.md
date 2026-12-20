# Property checks without a Lean dependency

Design-only. Not committed work.

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep Polyrun on Ruby, RSpec, Prism and the current mutation engine. Do not add Lean 4, a second specification language, or a `polyrun verify` command. A separate experimental gem may exist outside this repository. Polyrun does not absorb that gem, wrap it, or treat its exit status as a mathematical proof.

RBS remains the signature language already validated under `sig/`. Behavioral rules stay in RSpec examples that call the real implementation and compute the expected result independently. `graph check --prove` continues to accept a command exit status. [QUALITY.md](../QUALITY.md) already states that this status is not a mathematical proof.

The useful part of the reviewed proposal is the property, the input domain, and an independent oracle. Those already have a home in the [executable contracts plan](20261219102146_executable-mathematical-contracts.md). A new `Polyrun.property` DSL would duplicate RSpec without a second in-repo caller.

A Ruby-to-Lean translator is a second implementation. A Lean kernel can check the translated model. That check does not establish that MRI, the C coverage merger, file locks, or worker processes follow the model. The reviewed proposal states this translation gap. Any later research gem must keep `proved` scoped to the translated model and must compare generated results with the Ruby method on concrete inputs.

Coverage-count addition is associative on integer hits. That fact alone does not justify a merge rewrite. `merge_blob_tree` already reduces in-memory blobs pairwise. `merge_fragments` streams files in path order. Metadata merge keeps the first root, groups and track-files values. Branch records convert counts with `to_i`. Line hits convert with `Integer(..., exception: false)`. A proof that ignores those rules would describe a different function.

The `Shard.pick` sketch uses integer `||`. Polyrun pins map globs to shard indexes and win over serial rules and saved assignments. The integer sketch is a Ruby truthiness example, including `0 || 1 == 0`. It is not the placement contract.

Queue recovery, rendezvous reassignment and graph edits already have bounded executable checks. Queue correctness does not give exactly-once command execution. Graph planning currently accepts `replace_call_name` only. Independent-edit commutativity is outside that published operation set.

If a property later needs generated inputs, add a finite or seeded RSpec example with shrinking by hand on the failing case. Keep mutation as the existing detector of weak examples. Add a separate model checker only if crash or concurrency sequences become impractical to explore in Ruby, as the contracts plan already records.

## Next

1. Keep current contract work on reproduced defects and named domains. Do not open an implementation issue for Lean, RBS behavioral annotations, or a verify CLI. The later [executable properties plan](20261219165804_executable-properties-and-queue-contracts.md) records the implementation path if property objects are accepted.
2. If a coverage-merge change proposes a new reduction order, first write the accepted input domain, then compare left fold, pairwise reduction, both argument orders, Ruby and native paths, and a one-process control. Record any mismatch as a regression example before changing the algorithm.
3. If someone maintains `rbs-lean` elsewhere, require the prototype artifacts, the translator trust list, a differential run against MRI, and namespaced `%a{}` payloads. Nested `}` inside `%a{...}` is outside the RBS lexer. Re-check the reported test counts from those artifacts before citing them.
4. Leave `docs/QUALITY.md` wording unchanged unless a proof command is actually proposed. Any such command needs an RFC.

## Source

- [Formal verification ownership](20261116152529_formal-verification-extension.md)
- [Executable mathematical contracts](20261219102146_executable-mathematical-contracts.md)
- [Queue recovery and partition pressure](../issues/20261218052933_queue-and-partition-audit.md)
- [Branch coverage and partition checks](../issues/20261219102146_branch-coverage-and-partition-checks.md)
- [Mathematical checks for batches and forecasts](../issues/20261219114347_mathematical-checks-for-batches-and-forecasts.md)
- [RFC 0010](../../rfcs/0010-graph-and-quality-orchestration.md)
- [RBS annotations](https://github.com/ruby/rbs/blob/master/docs/syntax.md)
- [RBS lexer annotation tokens](https://github.com/ruby/rbs/blob/master/src/lexer.re)
- [Kazerounian, Vazou, Bourgerie, Foster, Torlak, Refinement Types for Ruby](https://arxiv.org/abs/1711.09281)
