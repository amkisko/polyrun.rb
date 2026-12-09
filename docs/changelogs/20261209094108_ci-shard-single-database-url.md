# Fix CI shard database exports and worker status

Carry the configured database and the planned shard identity through to the test process and report worker failures to CI.

## Participants

Andrei Makarov

## Decisions

- Use local worker index `0` for single-process database exports.
- Use the partition manifest as the source for the CI matrix index and total. Export those directly for a single matrix process and as the matrix fields alongside local worker identifiers during fan-out.

## Effects

- Single-process jobs receive `DATABASE_URL` and related exports from `polyrun.yml` when hooks are absent or disabled.
- Command-line shard overrides reach shard hooks and worker processes from the same plan that selects test paths.
- Standalone RSpec runs without a shard environment or hooks retain their normal summary.
- A worker terminated by `SIGTERM` reports status `143` to CI and teardown hooks.

## Source

- `docs/issues/20261209094108_ci-shard-single-database-url.md`
- `lib/polyrun/cli/ci_shard_hooks.rb`
- `lib/polyrun/cli/ci_shard_run_command.rb`
