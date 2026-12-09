# CI shard database, matrix identity, and worker status

## Participants

Andrei Makarov

## Decisions

- Export the database for local worker zero in single-process jobs, including when hooks are absent or disabled.
- Use the resolved partition manifest in all three `ci-shard-*` commands to keep path selection, shard hooks, and worker reporting aligned.
- Preserve the normal RSpec summary for standalone jobs without a shard environment or hooks.

## Effects

- The no-hook regression reproduced a missing database URL at `HEAD` and a matrix identity of `0/1` with the initial database patch. The child now receives `app_test_0`, matrix identity `1/3`, and the matching path `b.rb`.
- In the command-line override fixture, shard `1/2` previously ran suite hooks for a standalone job and parallel workers omitted the matrix fields. The single process and its shard hooks now see `1/2`. Both parallel workers receive that matrix identity and their own paths.
- A single worker terminated by `SIGTERM` previously returned status `0`. It now returns `143` and both teardown hooks receive `143`.
- The standalone RSpec regression verified that setting the shard total to `1` hid the test summary. The final run prints `1 example, 0 failures` and verifies the configured database name.

### Verification

- The five focused CI shard spec files passed 32 examples. The full `POLYRUN_COVERAGE=1 bundle exec rspec --format json` run passed 972 examples with zero failures and nine pending. The fresh coverage fragment measured 9082 of 9896 lines (91.77 percent), above the 90 percent gate.
- `bundle exec rubocop --cache false --format simple` passed across 423 files. The six-file lint rerun passed after the final spec edits. `bundle exec rbs -I sig validate` and `git diff --check` exited zero.
- Scope was the working-tree diff against `HEAD`. The false success on signal and the inconsistent matrix identity are medium-severity findings. The standalone summary suppression is low severity. All were observed through the CLI and verified by rerunning the failing examples.

### Resource and trace

- A local Ruby 4.0.2 fixture selected 40 out of 120 paths with `ci-shard-run`, a synthetic database configuration, and one process per job. Across ten alternating samples per revision, median wall time was 161.6 ms at `HEAD` and 155.2 ms after the patch. Median CPU time was 156.8 ms and 149.7 ms. Median peak RSS was 18.76 MiB and 18.66 MiB. The worker replaced the original process in every run and wrote no files in the fixture. The sample measures startup on arm64 macOS and does not establish a performance improvement.
- The terminal and child-process checks covered a normal RSpec summary, an empty shard, and a signal-terminated command. The new database values go to the requested worker environment. The fixtures used synthetic database names and made no live database connection. Sus argument dispatch was verified with a substitute executable.

## Next

- Publish 3.2.2 from `trunk/3-2-2` after the prepare candidate is accepted (`make release`).

## Source

- `lib/polyrun/cli/ci_shard_hooks.rb`
- `lib/polyrun/cli/ci_shard_run_command.rb`
- `spec/polyrun/cli_ci_shard_hooks_spec.rb`
- `spec/polyrun/cli_ci_shard_run_spec.rb`
- `spec/polyrun/cli_ci_shard_rspec_spec.rb`
- `spec/polyrun/cli_ci_shard_sus_spec.rb`
- `docs/changelogs/20261209094108_ci-shard-single-database-url.md`
