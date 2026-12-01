# Qualify alternative Ruby implementations

## Participants

Andrei Makarov

## Decisions

Use the main Polyrun gem on JRuby and TruffleRuby. Build the Ruby and Java platform gems from one specification. The Java package uses the Ruby coverage merger and omits the C extension. TruffleRuby Native builds that extension from the source gem. Keep the two Linux jobs advisory during the first round of qualification.

Exercise Spinel independently as a compiled worker and as a compiler for the full Polyrun CLI.

## Effects

- `ruby usr/bin/release.rb --build-only --output DIR` builds both platform artifacts and prints their SHA-256 digests. The release specs exercise platform metadata, partial upload recovery, and a conflicting registry digest without publishing. To resume a partial upload, retain and use the exact tested artifacts with `ruby usr/bin/release.rb --artifacts DIR`.
- `ruby usr/scripts/smoke_polyrun_engine.rb DIR` exercises isolated RubyGems and Bundler installs, local and CI shards, worker status and cleanup, and reports. The installed CLI test exposed exits on JRuby and TruffleRuby that skipped worker teardown when the parent received `SIGTERM`. Explicit handlers route `SIGINT` and `SIGTERM` through the worker cleanup path.
- JRuby 10.0.8.0 and TruffleRuby Native 40.1.0 report support for line coverage. Both report that branch collection is unavailable. The collector fails an explicit request for branch collection before registering output.
- TruffleRuby Native provides bare arrays in `Coverage.peek_result`. Polyrun now uses those arrays for per-example line deltas.
- A local `polyrun config partition.paths_file` and `polyrun build-paths` probe read the same YAML and generated the same sorted paths on both engines. In separate API probes, TruffleRuby parsed a method with Prism and recorded a call with TracePoint. JRuby's isolated gem home could not load Prism. The call appeared in JRuby's TracePoint output only when the probe ran with `--debug`.
- `make smoke-spinel` passed on macOS arm64 with Spinel 2026.11.29 (revision 355f03cb3). The compiled worker used the legacy partition code and received the expected files and shard index from Polyrun.
- `ruby usr/scripts/smoke_polyrun_spinel.rb --cli` exited 1 with the same compiler. Strict compilation stopped at `require "coverage"` in the main collector because Spinel could not resolve the library.
- Compiling `legacy/bin/polyrun` with `spinel --strict-require -I legacy/lib` produced an executable. Running its `version` command exited 1 because the executable could not resolve the legacy loader's computed require for `polyrun/legacy/version`.

### Validation

- `make test` passed in a disposable checkout on MRI 4.0.2. RuboCop checked 410 files without offenses, RBS validation passed, and all five test workers exited successfully.
- `make smoke-engine` built both local artifacts and passed on MRI 4.0.2.
- `bundle exec rspec spec/polyrun/coverage/{example_diff,collector}_spec.rb spec/polyrun/cli/run_shards_worker_interrupt_spec.rb spec/release_spec.rb` passed with 50 examples and zero failures.
- `ruby usr/scripts/smoke_polyrun_engine.rb DIR` passed on macOS arm64 with MRI 3.4.13 and 4.0.2, JRuby 10.0.8.0 with OpenJDK 25.0.2, and TruffleRuby Native 40.1.0.
- The same command passed on Linux x86-64 under local emulation with JRuby 10.0.8.0 and Temurin JDK 21.0.13.1, and with TruffleRuby Native 40.1.0.
- The local test artifacts for 3.1.0 measured 199680 bytes for the source gem and 197120 bytes for the Java gem. The earlier source-only build measured 199168 bytes.

## Next

- Verify the first hosted Linux jobs before making them release gates.
- Qualify graph, tracing, measurement, queue, and external framework or database integrations per engine before listing them as supported. Evaluate additional Ruby releases and TruffleRuby JVM mode against the same installed checks.
- Re-run the strict CLI probe when Spinel can load the required standard library. Re-run the compiled worker check when adopting a new Spinel release.

## Source

- [RFC 0012](../../rfcs/0012-alternative-ruby-implementations.md)
- [Qualification plan](../plans/20261201162752_support-alternative-ruby-implementations.md)
- [Linux compatibility workflow](../../.github/workflows/alternative-rubies.yml)
- [RubyGems offline platform selection](../dependencies/20261201175600_rubygems-local-platform-selection.md)
- [Spinel 2026.11.29](https://github.com/matz/spinel/releases/tag/2026.11.29)
