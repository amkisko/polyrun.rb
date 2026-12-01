# Support alternative Ruby implementations

## Participants

Andrei Makarov

## Decisions

Qualify the main `polyrun` gem on JRuby and TruffleRuby according to RFC 0012. Keep the existing MRI checks as the baseline and run the first alternative-engine checks on x86-64 Linux. The existing legacy package and its release checks stay under RFC 0011.

The candidate engines below are implementation targets. A published support claim depends on passing the corresponding installed-gem checks.

- TruffleRuby Native 40.1.0 is the first source-gem candidate. Qualify JVM mode in its own job if there is a deployment that needs it. [TruffleRuby release](https://github.com/truffleruby/truffleruby/releases/tag/graal-40.1.0)
- JRuby 10.0.8.0 with JDK 21 is the first Java artifact candidate. The 10.0 series targets Ruby 3.4 and its initial release set Java 21 as the minimum. [JRuby 10.0.8.0 release](https://www.jruby.org/2026/11/05/jruby-10-0-8-0) and [JRuby 10.0 requirements](https://www.jruby.org/2025/04/14/jruby-10-0-0-0.html)
- JRuby 10.1.3.0 is a second candidate for Ruby 4.0 compatibility. Confirm its supported JDK and CI availability before pinning the job. [JRuby releases and compatibility branches](https://www.jruby.org/download)

Use the Ruby interpreter and POSIX process contract as the test dimensions. A fixture command covers delegation to application test runners. A Rails version matrix does not enter this work.

## Effects

The first confirmed alternative-engine release would cover installing Polyrun, planning and running local or CI shards, and merging test artifacts. It would also state which optional features have passed on each engine. JRuby users would receive the same public Ruby code in an extension-free artifact. The current native extension sources and MRI performance checks would remain available.

Each added target will require a maintained runner, reproducible artifact installation, and release evidence. The two-artifact JRuby release can temporarily have one visible platform if the second upload fails. The release procedure needs to detect and recover that state.

## Next

### 1. Establish capability and artifact baselines

Work in clean checkouts and disposable gem homes. Use the actual target Ruby to run both the packaged CLI and any Ruby worker. Capture engine and engine version, `RUBY_VERSION`, RubyGems and Bundler versions, `Gem::Platform.local`, OS and architecture, and JDK or TruffleRuby mode when applicable. Keep this identity in CI output and attach it to results.

- Build the existing `polyrun.gemspec` with `gem build`. Install that exact file into an empty gem home on MRI, TruffleRuby Native, and JRuby. Run `polyrun version` and `require "polyrun"` from a fixture directory outside the checkout. Record the install and command exit codes, whether the extension was built and loaded, and the first failure if any.
- Run a two-worker fixture that publishes argv, shard variables, and its own engine. Give one worker a child process. Check process-group cleanup, stdout and stderr routing, and the exit statuses for a worker error, a wall timeout, an idle timeout, and an interrupt. Use observable files, process exit statuses, and bounded deadlines.
- Probe actual line, branch, and per-example coverage with a fixture containing both executed and unexecuted code. Record the `Coverage` result shape, backend, and CLI outcome. Probe Prism parsing and `TracePoint` separately. Treat missing APIs and empty or incomplete measurements as different outcomes.
- Freeze the starting gem size, clean-install time, cold CLI time, and merge time and peak resident memory on the same fixtures. Reuse the repository's merge benchmarks where they run. Record warmed JVM measurements separately from cold runs. Use the observed baseline to agree resource budgets before making an engine required.

These are feasibility checks for the launch and package contracts. Keep their results with the implementation issue when it opens. The present plan records targets and acceptance criteria.

### 2. Qualify TruffleRuby with the source gem

Use the existing built source artifact first. Confirm that the installed CLI loads and the native extension really loads before running parity checks. Exercise `spec/polyrun/coverage/merge_native_spec.rb`, `merge_native_html_spec.rb`, and `native_integer_contract_spec.rb` with native acceleration asserted. Repeat the merge and report cases with the Ruby backend and compare the results. Existing native specs can otherwise skip when the extension is missing.

If extension compilation or parity fails, reduce it to one C API call or arithmetic case and verify the smallest correction against both MRI and TruffleRuby. If a fix requires a different package contract, return to RFC 0012 with the observed failure before publishing that target.

### 3. Qualify JRuby with a Java platform artifact

Build the plain `ruby` source artifact and the `java` variant from the same package specification and source revision. Make the variant selection an explicit build choice. Keep `extensions` empty on `java`, retain the Ruby fallback and executable, and keep the existing version, runtime dependencies, and Ruby compatibility floor. Inspect the built gem metadata and file list. [RubyGems extension and platform metadata](https://guides.rubygems.org/specification-reference/#extensions)

Put both variants in a disposable local cache. Test ordinary `gem install` and Bundler resolution from the cache on MRI and JRuby. Exercise a fresh lock and an existing lock that already has the `java` platform. Check that the selected installed gem has the intended platform, that JRuby can install without a C compiler, and that MRI still builds and uses native acceleration. If a platform-pinned or force-source bundle behaves differently, reproduce and document the supported installation path.

Run the installed-artifact checks without the development bundle first. Review MRI-specific benchmark and profiler dependencies such as `stackprof` separately before trying the repository suite on JRuby. Keep the current MRI performance jobs. Reuse the project's ordinary RSpec support for the portable tests once dependencies resolve.

### 4. Prove the shared CLI and artifact contracts

Use the same inputs and expected results across qualified engines. Make the portable smoke invoke the installed executable as a subprocess. Keep one fixture per failure mode where the existing specs do not exercise it. Add regressions before changing production behavior.

- Run `version`, `config`, `build-paths`, and `plan`. Compare deterministic partition outputs including shard index, path membership, and seed behavior.
- Run generic local shards, a named test-runner wrapper, and a matrix job with local fan-out. Verify literal arguments, environment isolation, worker log contents, status ordering, and absence of surviving descendants. Reuse the CLI CI-shard and worker-output specs. Keep `124` for the worker wall timeout and `125` for the idle timeout.
- Test coverage merges from another engine as well as local fragments. Verify ignored and absent lines, branches, large counts, and the same threshold outcomes. Include timing, failure, and JUnit conversions. Verify normalized artifacts rather than execution time or platform-specific paths.
- Qualify collection separately at line, branch, and per-example granularity. Confirm that the fixture yields the expected measurements. When an explicit capability is unavailable, exercise the exit status and diagnostic and verify that no successful report is left behind.
- Exercise the Quick runner, queue claim and recovery under concurrent workers, shell and Ruby hooks, and the database command boundary. Use protocol fixtures and local test commands. Run the existing acceptance tests for a real database feature only if that feature is being claimed for the engine.
- Verify graph and mutation with Prism, observation with `TracePoint`, and measurement with real worker resource counters. Record feature-level results. Treat profiler-only development tools independently of the shipped CLI.

### 5. Add CI and document the exact scope

Start with manually runnable installed-gem checks for TruffleRuby Native and JRuby on Linux. Add advisory pull-request jobs once the probes pass. Pin the verified engine and JDK or distribution pair. Check that the repository's pinned setup action can install those versions before choosing a runner or changing the action version. Reuse the existing action where it supports the pin. [ruby/setup-ruby](https://github.com/ruby/setup-ruby)

Keep the MRI test and native build jobs. Add a required release gate per engine only after its installed-artifact suite and portable workflow match the contract. Log the package platform and merger backend so a skipped native test or a fallback install cannot be mistaken for a native pass. Include added job time and build size with the recorded resource baseline.

List the confirmed interpreter versions, host platforms, tested modes, installation requirements, backend, and optional feature coverage in the main README and release notes. Keep other engines and platforms outside the table until the same checks pass. Prefer a named user workload and an available runner when choosing the next target.

### 6. Build, publish, and recover per platform

Extend the local release path in `usr/bin/release.rb` through existing release checks and a testable build step. Add an artifact-only invocation that completes without registry writes or Git tags. Test the real output with the release specs. Review publication only after the artifacts have passed their matrix and the working tree is ready for release.

Record the version, platform, size, and SHA-256 from the exact artifacts. Before publishing, verify that both files passed their intended install routes. After each upload, verify the registry's platform entry for that release. If an upload partially succeeds, retain the tested artifacts, reconcile the uploaded variant, and retry only the missing variant. Use the existing version for the retry and keep the same bytes. Complete the release announcement and tag after the expected variants are visible.

If a published engine regresses, record the affected version, platform, and feature and give users the last verified version. Correct the package or feature in a new release. Preserve the MRI release path and keep the alternative-engine claim tied to verified artifacts.

## Source

- [RFC 0012](../../rfcs/0012-alternative-ruby-implementations.md)
- [Implementation and validation](../issues/20261201172900_alternative-ruby-implementations.md)
- [RFC 0011](../../rfcs/0011-polyrun-legacy.md)
- [Main gemspec](../../polyrun.gemspec) and [native merger loader](../../lib/polyrun/coverage/merge_native.rb)
- [Worker spawn and wait](../../lib/polyrun/cli/run_shards_parallel_children.rb) and [timeouts](../../lib/polyrun/cli/run_shards_parallel_wait.rb)
- [Coverage collector](../../lib/polyrun/coverage/collector.rb) and [per-example coverage](../../lib/polyrun/coverage/example_diff.rb)
- [Current test workflow](../../.github/workflows/test.yml), [native extension workflow](../../.github/workflows/native-extension.yml), and [release script](../../usr/bin/release.rb)
