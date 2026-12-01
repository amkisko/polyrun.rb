# Dependency graph audit (2026-12-01)

Full audit depth: Pass 0 recon, Pass 1 security, Pass 2 freshness (stable libyears), Pass 3 ecosystem, Pass 4 disposition sweep. Published `polyrun` and `polyrun-legacy` declare zero runtime gem dependencies; third-party gems are development, test, appraisal, example, or automation.

## Participants

Andrei Makarov (@amkisko)

## Decisions

Security assessments (Pass 1):

- Trigger: `bundle-audit check --no-update` after `bundle-audit update` (ruby-advisory-db commit `c31890ba`, last updated 2026-11-30). Assessment targets named below.
- Root `Gemfile.lock`, `gemfiles/ruby34.gemfile.lock`, `gemfiles/ruby40.gemfile.lock`: status `not_affected` for scanner matches (none reported). Observed: "No vulnerabilities found" on each.
- Published gem runtime (`polyrun` / `polyrun-legacy` execute path): status `not_affected` for example-graph advisories. Justification: component not present (zero runtime gemspec dependencies).
- Example Bundler graphs (local gitignored locks; four unique trees, Rails was `8.1.3.1`): status was `affected`, now `fixed` after Gemfile floor bumps and local `bundle lock --update`. Critical matches included Active Storage `GHSA-f3w6-w445-fwh9` / `CVE-2026-122006` and websocket-driver `GHSA-pf93-24xc-xgxc`. Disposition: `upgrade` applied.
- Example npm graphs (`examples/complex/polyrepo_demo`, `examples/multi_capybara/multi_demo`): status was `affected` (vite `8.0.16`, source-map-js `1.2.1`), now `fixed` after `npm audit fix` (vite `8.4.0`, source-map-js `1.3.0`). Disposition: `upgrade` applied.

Disposition sweep (Pass 4) for direct library development dependencies (locked from root `Gemfile.lock`):

- `appraisal` 2.5.0, tier dev/test — disposition `keep`. Why: latest stable; upstream push 2025-09-08. Evidence: rubygems API + GitHub. Next: none for version; watch 3.0 RC separately.
- `benchmark` 0.5.0, tier dev/test — disposition `keep`. Why: latest stable; ruby/benchmark active. Next: none.
- `benchmark-ips` 2.15.1, tier dev/test — disposition `keep`. Why: latest stable. Next: none.
- `memory_profiler` 1.1.0, tier dev/test — disposition `keep`. Why: latest stable. Recon watch: upstream last push 2026-03-22 (~8 months). Next: none unless bench work needs a newer API.
- `parallel` 2.3.0, tier hot-path transitive via RuboCop (was direct Gemfile pin) — disposition `remove` applied. Why: Gemfile comment claimed CI Ruby 3.2 while `required_ruby_version` is `>= 3.4`. Evidence: after removing the pin, root and appraisal locks keep parallel 2.3.0 as a RuboCop transitive only (`direct_parallel=false`). Next: none.
- `rake` 13.4.2, tier dev/test — disposition `keep`. Why: latest stable. Next: none.
- `rbs` 4.2.0, tier dev/test — disposition `keep`. Why: latest stable (ignore prerelease). Next: none.
- `rspec` 3.13.2, tier dev/test — disposition `keep`. Why: latest stable (4.x is beta). Next: none until RSpec 4 stable.
- `rubocop-rspec` 3.10.2, tier dev/test — disposition `keep` (blocked upgrade). Why: 3.11.0 requires `rubocop ~> 1.92` while `standard` 1.57.0 pins `rubocop ~> 1.91.0`. Evidence: Bundler resolution failure when gemspec floor was raised to `~> 3.11`. Next: retry when standard publishes a rubocop 1.92 band.
- `rubocop-thread_safety` 0.8.0, tier dev/test — disposition `keep`. Why: latest stable. Next: none.
- `stackprof` 0.2.28, tier dev/test — disposition `keep`. Why: latest stable. Recon watch: last push 2026-03-24. Next: none.
- `standard` 1.57.0, tier dev/test — disposition `keep`. Why: latest stable; pins rubocop 1.91.x deliberately. Transitive rubocop 1.93.0 lag is parent-gated. Next: none until standard releases a newer rubocop band.
- `standard-custom` 1.0.2, tier dev/test — disposition `keep`. Why: latest stable; last registry publish 2023-07-13 but still current. Next: none.
- `standard-performance` 1.9.0, tier dev/test — disposition `keep`. Why: latest stable. Next: none.

Graph and automation findings (not single-package dispositions):

- Appraisal locks still lag root on several transitive specs (including json 2.21.2 vs root 3.1.0). Scanner still clean. Direct `parallel` pin removed from appraisal gemfiles; fuller graph sync left open (not required for advisory clearance).
- Dependabot covers only `/` bundler and github-actions. No bundler entries for `examples/**`, no npm ecosystem. Deliberate prior decision left appraisal outside Dependabot (`docs/issues/20260907141000_engineering-and-dependency-audit.md`). Gap remains for example Rails and Vite graphs.
- `dependency-audit.yml` stays `workflow_dispatch` only per `docs/issues/20260917123253_ci-drop-automatic-dependency-audit.md`. Makefile has no local audit target mirroring CI.
- GitHub Actions pins use commit SHAs with version comments (healthy pin hygiene). Dependabot groups actions weekly.

Freshness (Pass 2), stable releases only, band table: compact application graph guidance from skill `libyears.md`:

- Direct development packages: total stable libyears `0.475`, average `0.034` (N=14). Sole lag: `rubocop-rspec` 3.10.2 → 3.11.0. Major-version distance to latest stable: none. Coverage: library has an RSpec suite and appraisal CI; no spike-upgrade run in this episode.
- Band reading: low total lag for a compact graph. Inference only: upgrade cost for the one outdated direct gem is small.

Ecosystem / recon (Pass 0 and Pass 3):

- Hot-path third-party gems: none. Runtime contract is stdlib plus first-party native extension `ext/polyrun_coverage_merge`.
- Maintainer clusters for remaining direct gems: ruby/*, rspec/*, rubocop/*, standardrb/*, thoughtbot/appraisal, grosser/parallel, SamSaffron/memory_profiler, tmm1/stackprof, evanphx/benchmark-ips. Confidence medium (GitHub org/author from registry metadata and `gh api repos/...`).
- Watch (inference, medium confidence): `memory_profiler` and `stackprof` upstream push age ~8 months; `appraisal` registry stable publish age since 2023-07-14 with repo still receiving pushes in 2025.
- Duplicate capability: none found among direct gems (lint stack is Standard-owned; bench tools split by role).
- Native/platform surface: first-party C extension; `stackprof` native; example graphs pull nokogiri/sqlite3 platform gems.

## Effects

Audit commands and observed results:

- `bundle-audit update` — ruby-advisory-db advisories 1414, commit `c31890ba65ef0ee6d07c6606fba3ffe83a676cf3`.
- `bundle-audit check --no-update --gemfile-lock` on `Gemfile.lock`, `gemfiles/ruby34.gemfile.lock`, `gemfiles/ruby40.gemfile.lock` — No vulnerabilities found.
- Same check on example `Gemfile.lock` paths before upgrade — vulnerabilities found; unique affected package names 14–15 per lock; critical hits on activestorage and websocket-driver.
- `bundle outdated --only-explicit` — only `rubocop-rspec` 3.10.2 → 3.11.0 among explicit development gems.
- Rubygems API and `gh api repos/<owner>/<repo>` — as listed under Decisions.

Upgrade episode (applied after the audit pass):

- Example Gemfile floors raised: `rails "~> 8.1.4", ">= 8.1.4.1"`, `sqlite3 ">= 2.10.2"`, `puma ">= 8.0.4"` in the four unique demo trees (`examples/cost_balancing/rails_demo` is a symlink to `examples/multi_database/multi_demo`).
- Local example locks refreshed with `bundle lock --update`; post-upgrade `bundle-audit` clean on all unique example locks (Rails `8.1.4.1`, puma `8.1.4`, websocket-driver `0.9.1`, and related patched gems). Example locks remain gitignored.
- `npm audit fix` in both Vite demos — vite `8.4.0`, source-map-js `1.3.0`; `npm audit` reports 0 vulnerabilities.
- Removed direct `parallel` pin from root `Gemfile` and appraisal gemfiles; `bundle lock` keeps parallel 2.3.0 as RuboCop transitive only.
- `rubocop-rspec` 3.11.0 blocked by standard/rubocop band conflict; left at 3.10.2.
- Upgrade impact class for example Rails/security bumps: `patch-safe` for this repo (demo/dev graphs; no polyrun hot-path gem usage of Rails APIs). Resource compare: shipped gem bytes unchanged (zero runtime deps); lockfile byte deltas recorded (example Bundler locks grew ~1 KiB each; npm locks shrank ~1.4 KiB). Boot CPU/RSS for demo apps not sampled (n=0; open if demos become a ship path).

## Next

- Retry `rubocop-rspec` 3.11.0 when `standard` allows `rubocop ~> 1.92`.
- Decide whether Dependabot should cover `examples/**` bundler directories and npm; keep CI audit on-demand unless that decision changes.
- Optional local mirror: Makefile target that runs the same multi-lockfile `bundle-audit` loop as `.github/workflows/dependency-audit.yml`.
- Note: example `Gemfile.lock` paths stay gitignored; Gemfile floors are the durable pin. Local locks were refreshed and audited clean; CI must regenerate or rely on floors.

## Source

- `.agents/skills/dependency-audit/` (dependency-audit, libyears, disposition-sweep, vulnerability-assessment)
- `polyrun.gemspec`, `legacy/polyrun-legacy.gemspec`, `Gemfile`, `Gemfile.lock`, `gemfiles/*.gemfile.lock`
- `examples/**/Gemfile.lock`, `examples/**/package-lock.json`
- `.github/workflows/dependency-audit.yml`, `.github/dependabot.yml`
- `docs/issues/20260907141000_engineering-and-dependency-audit.md`
- `docs/issues/20260917123253_ci-drop-automatic-dependency-audit.md`
- Rails security advisories linked from bundler-audit (including https://github.com/rails/rails/security/advisories/GHSA-f3w6-w445-fwh9)
- websocket-driver https://github.com/faye/websocket-driver-ruby/security/advisories/GHSA-pf93-24xc-xgxc
- npm GHSA for vite / source-map-js via `npm audit`
- Rubygems.org API and GitHub repository API as cited under Effects
