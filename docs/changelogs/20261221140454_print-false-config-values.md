# Print false configuration values from polyrun config

## Participants

Andrei Makarov (@amkisko)

## Decisions

Keep dotted lookup indifferent to string and symbol keys. Return a present `false` instead of treating it as a missing key. Cover false and missing values as separate CLI results.

## Effects

`polyrun config` now prints `false` for a declared false leaf and still exits 1 when the path is absent. The lookup no longer substitutes a symbol key after a present string key whose value is `false`.

The focused specs failed on the old `||` fallback and passed after the key-presence check.

## Source

- [Issue](../issues/20261221140454_false-config-value-lookup.md)
- [Changelog](../../CHANGELOG.md)
- [Dotted path lookup](../../lib/polyrun/config/dotted_path.rb)
- [Config command](../../lib/polyrun/cli/config_command.rb)
