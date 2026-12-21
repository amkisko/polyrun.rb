# Keep method definitions when mutating method-level rescue bodies

## Participants

Andrei Makarov (@amkisko)

## Decisions

Replace only the executable body of a method that uses method-level `rescue` or `ensure`. Keep the `def` header and the closing `end`. Treat a method that disappears at load time as a failed mutation, not as a killed body.

## Effects

Prism reports the implicit begin node of a method-level rescue as covering the whole definition. Body mutation previously deleted the method. A later `private_class_method` call then failed while loading the mutated file, and `mutate` reported `COMMAND_FAILED`.

The replacement span now starts at the first statement or clause and ends at the last clause content. The definition remains loadable. `spec/polyrun/quality/mutation_operators_spec.rb` fails on the old span and passes after the fix.

Checkout quality gates also changed in this tree. `make properties` validates and runs the properties suite. `make mutate` also mutates that suite. `make quality-self` runs properties first. The quality CI job runs `make properties` before the gem-size check.

## Source

- [Issue](../issues/20261221121152_method-rescue-body-mutation.md)
- [Operators](../../lib/polyrun/mutation/operators.rb)
- [Mutation operators spec](../../spec/polyrun/quality/mutation_operators_spec.rb)
