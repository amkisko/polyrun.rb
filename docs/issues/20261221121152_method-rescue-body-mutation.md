# Keep method definitions when mutating method-level rescue bodies

## Participants

Andrei Makarov (@amkisko)

## Decisions

Replace only the executable body of a method that uses method-level `rescue` or `ensure`. Keep the `def` header and the closing `end`. Do not treat a missing method at load time as the intended body mutation.

## Effects

Prism reports the implicit begin node of a method-level rescue as covering the whole definition. Body mutation then deleted the method. A later `private_class_method` call failed while loading the mutated file, and `mutate` reported `COMMAND_FAILED`.

The replacement span now starts at the first statement or clause and ends at the last clause content. The definition remains loadable. `spec/polyrun/quality/mutation_operators_spec.rb` fails on the old span and passes after the fix.

Commands:

- `bundle exec rspec spec/polyrun/quality/mutation_operators_spec.rb` failed before the fix: 1 example, 1 failure. The report had `ok` false and four `COMMAND_FAILED` results with exit status 3.
- The same command passed after the fix: 4 examples, 0 failures.
- `bundle exec rubocop lib/polyrun/mutation/operators.rb spec/polyrun/quality/mutation_operators_spec.rb` reported no offenses.
- `make properties` passed 405/405.
- `make mutate` passed: self 7/7 killed, properties 6/6 killed.

## Next

The [3.3.2 preparation](../changelogs/20261221122130_release-3-3-2.md) includes this fix in an uncommitted candidate. Until consumers install that release, a method-level rescue followed by `private_class_method` still needs a loadable definition under the published engine.

## Source

- `lib/polyrun/mutation/operators.rb`
- `spec/polyrun/quality/mutation_operators_spec.rb`
