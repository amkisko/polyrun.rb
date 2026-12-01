# Prepare polyrun-legacy 0.1.0

## Participants

Andrei Makarov

## Decisions

Prepare the first experimental `polyrun-legacy` package at 0.1.0. Keep its version independent from the main `polyrun` gem. Publish from `legacy/` after review. This record covers the local artifact and changelog.

## Effects

The changelog entries moved under 0.1.0. `Polyrun::Legacy::VERSION` was already `0.1.0`.

The gemspec adds a contact email, a longer description, separate URLs for source, changelog, issues, and documentation, and RubyGems push and MFA settings. The archive includes the gemspec, contribution guide, code of conduct, and security policy alongside the README, changelog, MIT license, CLI, and library. It excludes `spec/` and `examples/`.

The prepared `legacy/polyrun-legacy-0.1.0.gem` was 28,672 bytes and had SHA-256 digest `e84cb7a83da590faabc5f0d31e054d94ac5e501a06c9e72927078a269e142ed2`. It requires Ruby 1.8.7 or newer and declares zero runtime gem dependencies. Loading the unpacked gem without Bundler gave `Polyrun::Legacy::VERSION` as `0.1.0`. `legacy/bin/polyrun version` also printed `0.1.0`.

Registry probe for `polyrun-legacy` 0.1.0 did not report an existing RubyGems version during this prepare.

### Validation

- `bundle exec rspec --options /dev/null legacy/spec`: exit 0, 32 examples, 0 failures on MRI 4.0.2 (includes packaging contract specs).
- `make smoke-legacy` with `POLYRUN_LEGACY_RUBY` unset: exit 0, skip message only.
- `POLYRUN_LEGACY_RUBY=… make smoke-legacy` passed on MRI 3.3.14, 3.4.13, 4.0.2, JRuby 10.0.8.0, and TruffleRuby Native 40.1.0.
- Focused CLI and configuration specs with `POLYRUN_LEGACY_RUBY` set to JRuby and TruffleRuby: exit 0.
- The preparation run used the earlier implementation record for MRI 1.8.7-p374. The follow-up audit ran a fresh smoke and installed-gem check on that interpreter. [MRI 1.8.7 verification](../issues/20261201194125_shard-execution-audit.md)
- `(cd legacy && gem build --strict polyrun-legacy.gemspec)`: exit 0.

## Next

Commit with the main 3.2.0 candidate. Run the remaining smoke targets in RFC 0011 before treating the full matrix as freshly verified. After approval, run `gem build polyrun-legacy.gemspec` from `legacy/`, verify the artifact, and publish it with `gem push polyrun-legacy-0.1.0.gem`.

## Source

- [Legacy changelog](../../legacy/CHANGELOG.md)
- [Legacy version](../../legacy/lib/polyrun/legacy/version.rb)
- [Legacy gemspec](../../legacy/polyrun-legacy.gemspec)
- [Legacy guide](../../legacy/README.md)
- [Legacy implementation and validation](../issues/20261201151300_polyrun-legacy.md)
- [Legacy engineering changelog](20261201151300_polyrun-legacy.md)
- [RFC 0011](../../rfcs/0011-polyrun-legacy.md)
- [Polyrun 3.2.0 preparation](20261201190700_release-3-2-0.md)
