# Quiet make test output

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep release-metric reports on the release command. Keep the full Polyrun mutation JSON on the direct `polyrun mutate` command. `make test` and `make mutate` keep the pass/fail signal and the mutation counts.

Release metric specs still assert printed limits and growth text. Those examples capture the stream. Other examples in that file discard command output unless `SPEC_VERBOSE=1`.

## Effects

After the change, `bundle exec rspec spec/release_metrics_spec.rb --format progress --no-color` printed 9 stdout lines and 0 stderr lines from 7 examples. The progress stream no longer mixed release reports or expected refusal messages into the example dots. The same command passed 7 examples with 0 failures.

`make mutate` previously printed the full mutation JSON, including each child property report. It now prints `self mutate: 7 killed, 0 survived` and `properties mutate: 6 killed, 0 survived` after a successful run and still fails the command when a mutation survives or the run is incomplete.

## Next

Property runs still print one JSON envelope each. Parallel RSpec still prints shard progress lines from Polyrun.
