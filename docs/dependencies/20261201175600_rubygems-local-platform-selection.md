# RubyGems local platform selection

## Participants

Andrei Makarov

## Dependency

RubyGems 4.0.6 from MRI 4.0.2 and RubyGems 4.0.20 from TruffleRuby Native 40.1.0.

## Symptom

An offline install by name reports that no valid Polyrun gem exists when the same local directory contains both the source and Java variants. The generic `ruby` variant is compatible with both interpreters.

## Evidence

Run `ruby usr/bin/release.rb --build-only --output DIR`. With either interpreter selected, enter DIR and run `gem install --local --no-document --version 3.1.0 polyrun` using an empty gem home. Both reproduced the no-valid-gem error. With only the generic gem in the directory, the same command installed successfully on TruffleRuby. Passing the generic archive's filename also installed successfully.

The MRI copy of `Gem::Source::Local#find_gem` gathers candidates by name and version and returns the first candidate with the greatest version. It does not filter candidates by platform before choosing between variants of the same version.

## Suggested fix

Use the compatible archive's filename for local RubyGems installs on MRI and TruffleRuby. Bundler can resolve the variants from a local cache. An upstream fix should select a platform-compatible candidate before breaking version ties. A regression test should put two variants of the same version in a temporary local directory.

## Source

- [Implementation and validation](../issues/20261201172900_alternative-ruby-implementations.md)
