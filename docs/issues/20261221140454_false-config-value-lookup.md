# Print a false configuration value from polyrun config

## Participants

Andrei Makarov (@amkisko)

## Decisions

Treat a present `false` as a value in dotted configuration lookup. Fall back from a string key to a symbol key only when the string key is absent. Keep a missing path as a missing value.

`polyrun config` already prints any non-nil result. The CLI still reports a missing key and exits 1 when the lookup returns nil.

## Effects

Published 3.3.1 and 3.3.2 both used `m[seg] || m[seg.to_sym]`. A string-keyed `false` is falsy, so the lookup continued to the absent symbol key and returned nil. `polyrun config start.prepare` then printed `polyrun config: no value for start.prepare` on stderr and exited 1, even when YAML stored `false`. `polyrun doctor` still read `start.prepare` through `start_config` and reported `no`.

The same drop applied to other false leaves, including this tree's `mutation.enabled` and `quality.observe.enabled`.

Before the fix, `bundle exec rspec spec/polyrun/config/dotted_path_spec.rb spec/polyrun/cli_config_spec.rb --format documentation` ran 15 examples with 2 failures. Nested string-key `false` returned nil. The CLI false-value example exited unsuccessfully.

After the fix, the same command passed 15 examples with 0 failures. `bundle exec rspec spec/polyrun/config spec/polyrun/cli_config_spec.rb spec/polyrun/cli_doctor_spec.rb spec/polyrun/config_spec.rb spec/polyrun/cli_start_prepare_spec.rb --format progress` passed 63 examples with 0 failures. `RUBOCOP_CACHE_ROOT=tmp/rubocop-cache bundle exec rubocop lib/polyrun/config/dotted_path.rb spec/polyrun/config/dotted_path_spec.rb spec/polyrun/cli_config_spec.rb` inspected 3 files with no offenses. `bundle exec rbs -I sig validate` exited 0. `bundle exec rspec --format json --out tmp/false-config-rspec.json` produced 1247 examples, 0 failures, 9 pending and 0 errors outside examples.

`bundle exec ruby bin/polyrun config mutation.enabled` printed `false` and exited 0. A missing path still printed `polyrun config: no value for start.prepare` and exited 1.

## Next

Published 3.3.2 still has the lookup. Consumers need a later release before `polyrun config` can print `false`.

## Source

- `lib/polyrun/config/dotted_path.rb`
- `lib/polyrun/cli/config_command.rb`
- `spec/polyrun/config/dotted_path_spec.rb`
- `spec/polyrun/cli_config_spec.rb`
