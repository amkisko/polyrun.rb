# RFC 0012: Alternative Ruby implementations

- Type: Standards Track
- Status: Draft
- Created: 2026-12-01
- Author: Andrei Makarov
- Relates: RFC 0003, RFC 0004, RFC 0010, RFC 0011

## Summary

Support running the main Polyrun gem itself on selected JRuby and TruffleRuby releases. Start with installation, sharding, and artifact reporting on Linux. Qualify runtime instrumentation separately on each implementation because it depends on additional APIs.

## Motivation

Teams that run their applications on JRuby or TruffleRuby need a test runner that can install and run under the same Ruby interpreter and Bundler environment. The main gem tests MRI 3.4 and 4.0, and its installation currently builds a C coverage-merge extension. Its pure Ruby merge already provides a candidate backend where the extension is unavailable.

## Guide-level explanation

With a supported interpreter selected, installation and the basic workflow use the existing gem and commands:

```sh
gem install polyrun
polyrun plan --paths-file spec/spec_paths.txt --shard 0 --total 2
polyrun run-shards --paths-file spec/spec_paths.txt --workers 2 -- bundle exec rspec
polyrun merge-coverage -i 'coverage/polyrun-fragment-*.json' -o coverage/merged.json
```

The support guide names the tested engine release, Ruby compatibility version, execution mode, and operating system. It also names each validated optional feature. Applications can continue to choose their test interpreter explicitly in the command passed to `run-shards`.

## Reference-level explanation

### Supported targets

The main gem keeps its Ruby language requirement of 3.4 or newer and its existing MRI jobs. Qualify TruffleRuby Native and JRuby on x86-64 Linux. Specify the JRuby and JDK versions together. Check TruffleRuby JVM mode, macOS, and additional architectures independently before listing them. The initial candidate releases and validation steps live in the [implementation plan](../docs/plans/20261201162752_support-alternative-ruby-implementations.md).

The legacy package keeps the MRI/POSIX contract in RFC 0011. Its process launcher and older Ruby version checks remain independent of main-gem engine qualification.

### Installation

Use the same gem name, version and public commands on each supported engine. Keep the existing source artifact for MRI and test that artifact on TruffleRuby. Provide JRuby a `java` platform artifact from the same source revision with no extension build. Confirm that RubyGems and Bundler select the intended artifact when both are available. Both variants retain the same public Ruby files and the existing runtime dependency policy.

The merge uses a loadable native backend when available and the Ruby backend otherwise. A loader fallback cannot substitute for a successful package install. Test backend selection on the installed artifacts and check merge equivalence on representative line, branch, and large integer inputs.

### Initial feature contract

- Run the installed CLI and load the public library. Resolve configuration, build path lists, and produce the same partition manifest for identical inputs.
- Execute local and matrix shards with the existing argument, environment, and failure-status contracts. Preserve worker output routing, shutdown, and descendant cleanup on timeout or interrupt for the qualified host.
- Merge and report stored coverage, timing, failure, and JUnit inputs with the existing formats. Coverage merging applies to supplied fragments. Collection on the current interpreter requires separate evidence.
- Verify the existing worker commands against fixture scripts without installing Rails. Framework and database integration versions remain under their existing support policies.

### Optional feature qualification

Measure line coverage, branch coverage, and per-example coverage independently through the collector. Qualify the Quick runner, queue, Ruby and shell hooks, database provisioning, and quality commands through their ordinary entry points before listing them for another engine. Graph and mutation tests must exercise the installed Prism API. Observation and resource measurement tests must exercise the interpreter's actual tracing or observation APIs.

When an explicitly requested feature requires an unavailable capability, report it before starting the affected operation. Preserve the command's failure contract. Reported coverage and quality results must reflect the data actually collected.

### Adoption and releases

Start candidate jobs as advisory. A support claim requires passing artifact installation and the initial feature contract on the named interpreter. Make qualified jobs required for releases and publish the exact engine and platform scope alongside release notes.

When a release advertises JRuby, build and verify both artifacts before publishing. Record their digests from the tested files. If one upload fails, reconcile the published platform and digest and retry the missing upload with the verified bytes. Announce the release after the expected variants are visible.

### Additional implementations

Admit another engine when a real caller supplies a workflow and the engine can run the packaged CLI, meet the Ruby language floor, and pass the same subprocess and artifact checks on a maintainable platform. Apply the same gate to a new platform or execution mode. Treat ingestion of reports from a different runtime as its own test case.

Spinel compiles a Ruby entry point into an executable. Qualify that executable as a shard worker by observing the paths and variables supplied by Polyrun. Exercise compilation of the Polyrun CLI separately with strict require handling so an absent standard library is reported before a CLI support claim. [Spinel](https://github.com/matz/spinel)

## Drawbacks

Alternative engines add installation paths, CI runtime, and release artifacts. Process and coverage APIs can differ even when two interpreters report the same Ruby version. Capability-specific support requires evidence and maintenance for each published feature.

## Rationale and alternatives

Test TruffleRuby against the current source artifact first because it implements the CRuby extension API and may need only targeted changes. A JRuby platform artifact keeps the current MRI acceleration and lets JRuby install the Ruby merger without a native build. A single generic artifact with a no-op extension build would still require an installer build path. A separate acceleration gem would add a package and a versioning relationship. Reconsider either packaging choice only if the two-variant installation check exposes a concrete failure. [TruffleRuby C API compatibility](https://github.com/truffleruby/truffleruby/blob/master/doc/user/compatibility.md#c-extension-compatibility)

## Prior art

RFC 0003 specifies shard identity and RFC 0004 specifies coverage formats. RubyGems supports install-time extensions and platform-specific gem variants. The JRuby project documents its C extension and `fork` boundaries. [RubyGems specification](https://guides.rubygems.org/specification-reference/#extensions) and [JRuby compatibility](https://github.com/jruby/jruby/wiki/Differences-Between-MRI-and-JRuby)

## Unresolved questions

- Which coverage and tracing capabilities pass execution probes on each pinned release and can be listed in the first support announcement?

## Implementation

Results and remaining qualification steps are in the [implementation issue](../docs/issues/20261201172900_alternative-ruby-implementations.md).
