# Rails 8.1.3.1 and related advisories in example lockfiles

## Participants

Andrei Makarov (@amkisko)

## Dependency

- rails and related gems were locked at `8.1.3.1` in local example `Gemfile.lock` trees (gitignored)
- Also matched before upgrade: addressable `2.9.0`, crass `1.0.7`, graphql `2.6.7` (two demos), loofah, nokogiri `1.19.4`, puma `8.0.2`, rack `3.2.6`, rails-html-sanitizer `1.7.1`, sqlite3 `2.9.6`, websocket-driver `0.8.2`
- Durable floors now in example Gemfiles: `rails "~> 8.1.4", ">= 8.1.4.1"`, `sqlite3 ">= 2.10.2"`, `puma ">= 8.0.4"`

## Symptom

`bundle-audit check` failed on every local example `Gemfile.lock`. Critical scanner matches included Active Storage arbitrary file write/read (`GHSA-f3w6-w445-fwh9` / `CVE-2026-122006`) and websocket-driver message corruption/DoS (`GHSA-pf93-24xc-xgxc`).

## Evidence

- Command: `bundle-audit update` then `bundle-audit check --no-update --gemfile-lock examples/.../Gemfile.lock`
- Unique trees: `examples/simple/simple_demo`, `examples/multi_database/multi_demo` (also reached as `examples/cost_balancing/rails_demo` symlink), `examples/multi_capybara/multi_demo`, `examples/complex/polyrepo_demo`
- After Gemfile floor bumps and `bundle lock --update`: rails `8.1.4.1`, puma `8.1.4`, websocket-driver `0.9.1`; `bundle-audit` reports no vulnerabilities on those locks
- Full graph audit: `docs/issues/20261201172615_dependency-graph-audit.md`

## Suggested fix

- Done for this repo: raise example Gemfile floors and refresh local locks; keep floors in git because example locks are gitignored

## Trigger

- Full dependency graph audit on 2026-12-01

## Assessment target

- Example demo Bundler graphs only
- Published `polyrun` / `polyrun-legacy` runtime: separate assessment `not_affected` (runtime gems absent)

## Advisory

- Critical: `GHSA-f3w6-w445-fwh9` / `CVE-2026-122006` (activestorage), `GHSA-pf93-24xc-xgxc` (websocket-driver)
- Additional high/medium/low matches listed by bundler-audit on the same locks before the upgrade

## Status

- Example graphs after upgrade: `fixed` (local locks clean; Gemfile floors prevent regression on re-resolve)
- Published gem runtime: `not_affected` (component not present)

## Applicability

- Example apps load Rails, Puma, Active Storage, and websocket-driver through their Gemfiles. Exploitability depends on which demo features are exercised locally; scanner match confirmed component presence before the bump.

## Priority

- Credible exposure is local/demo and documentation smoke, not the published gem.

## Disposition

- `upgrade` applied (Gemfile floors + local lock refresh)

## Next

- None for this advisory cluster unless a later `bundle-audit` on regenerated example locks fails

## Source

- https://github.com/rails/rails/security/advisories/GHSA-f3w6-w445-fwh9
- https://github.com/faye/websocket-driver-ruby/security/advisories/GHSA-pf93-24xc-xgxc
- ruby-advisory-db via bundler-audit 0.9.3
- `docs/issues/20261201172615_dependency-graph-audit.md`
