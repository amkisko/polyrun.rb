# Quality tool configuration

Graph, mutation, observation, and measurement are disabled by default. Enable a feature in `polyrun.yml`, or pass `--enable` for one invocation. `--no-enable` disables it for that invocation even when configuration or the environment enables it. Shared defaults never enable features. Existing test workers do not run these tools automatically.

All graph and mutation implementation ships in the Polyrun gem. No other graph or mutation package, executable, database, or source checkout is needed. Test commands still use the consuming project's ordinary dependencies.

## Property settings

Enable [property checks](QUALITY.md#property-checks) independently of `quality.enabled`. Use `--enable` for one configured invocation. `--no-enable` wins. Configuration inspection does not load property files.

```yaml
suites:
  checks:
    quality:
      property:
        enabled: true
        files: [test/stack_properties.rb]
        cases: 100
        max_discards: 100
        max_nodes: 4096
        max_value_bytes: 65536
        max_words: 16384
        timeout: 60
        max_output_bytes: 1048576
        shrink: {enabled: false, max_attempts: 200, timeout_ms: 5000}
```

The example shows the defaults except for activation and files. List 1 to 128 distinct relative Ruby files up to 16 MiB each. Symlinks and traversal are invalid. Each property receives 1 to 100000 accepted generated cases plus explicit examples. Allow 0 to 100000 discards. Override those counts with `--cases` and `--max-discards`. Node, encoded byte and random word limits apply per input. The child timeout in seconds and combined output limit cover the whole operation. All five limits can be lowered to a positive integer. Stricter root, quality, `POLYRUN_TIMEOUT` and `POLYRUN_MAX_OUTPUT_BYTES` bounds apply. Shrinking accepts 1 to 10000 proposals and 1 to 5000 milliseconds per failure. The child deadline still applies.

### Verification and disposable fixtures

Use these optional settings only for public, synthetic generator definitions, constants, examples and fixtures. Setting `revisions` declares that their fingerprints can appear in the report. Change each public label when its corresponding contract changes. The worker also records the Ruby engine and version, external encoding, current UTC offset, draw limits and tool compatibility revision. Declare other locale, clock or external state changes in the fixture revision. Polyrun cannot restore external state.

```yaml
quality:
  property:
    enabled: true
    files: [checks.rb]
    revisions: {workload: first, fixture: seed_data, assertion: stable}
    public_fixtures: [fixture.json]
    retain_cases: true
    case_dir: private
```

Omit `public_fixtures` for label-only fixture declarations. Otherwise supply up to 16 relative files. Evidence files are bounded at 16 MiB each. Verification supports up to 4096 generator nodes after expanding shared branches. Use only lowercase public labels starting with a letter, followed by letters, digits or underscores, up to 64 characters.

Retention defaults to off. Before enabling it, create a private directory within the working root with mode `0700`. Keep it out of version control and CI uploads. The worker creates owner-only files with the original failing input and any smaller retained input. Existing names are never replaced. Project staging skips the reserved suffix `.polyrun-case.json`. Keep that suffix when moving files. Restrict access to the working tree and remove private inputs when no longer needed. Seed replay and report verification work with retention off.

Configure fault injection separately in a suite containing a trusted disposable adapter. Register each exception by name in Ruby. No plan can load a class by name. Use up to 32 ordered `raise_error` events with positive occurrence numbers increasing at each site. Enable a named plan with `--enable-faults` or `quality.faults.enabled`. The `--no-faults` switch vetoes a request.

```yaml
quality:
  property: {enabled: true, files: [fault_checks.rb], cases: 1}
  faults:
    enabled: false
    sites: [after_write]
    plans:
      lost_ack:
        - {site: after_write, occurrence: 1, action: raise_error, error: transient}
```

## Root defaults and feature settings

```yaml
workers: 2
timeout: 120
command: [bundle, exec, rspec]
max_output_bytes: 1048576
source_roots: [lib, app]
max_source_files: 100000
max_source_file_bytes: 10485760
max_source_bytes: 67108864
staging:
  max_files: 10000
  max_bytes: 67108864
  exclude: [vendor, node_modules, tmp, log, pkg, benchmarks]
  exclude_paths: [coverage]
  include_hidden: [.rspec, .ruby-version]
graph:
  enabled: true
  state_dir: .polyrun/graph
  timeout: 60
  max_nodes: 250000
  max_operations: 1000
  max_diff_bytes: 524288
  max_plan_bytes: 1048576
  max_receipt_files: 100000
mutation:
  enabled: true
  subjects: ['Account#save']
  operators: [literal, operator, body]
  max_workers: 32
  max_mutations: 1000
  max_subjects: 10000
  max_report_bytes: 16777216
  max_copy_bytes: 1073741824
quality:
  observe:
    enabled: true
    output: tmp/observed.json
    max_entries: 10000
    max_artifact_bytes: 16777216
    command: [ruby, -Ilib, test/probe.rb]
  measure:
    enabled: true
    label: tests
    output: tmp/measurement.json
    ceilings: {wall_s: 120}
  spec_quality:
    enabled: false
    min_line_churn: 50
    min_query_count: 20
    sample: 1.0
    strict: false
    profile: [cpu, mem]
```

Create parent directories for configured outputs before running commands. Arrays of command arguments execute directly; no shell splitting or interpolation is applied. A command after `--` replaces the configured command. CLI subjects or observed files replace their configured lists; repeated CLI selections accumulate within that invocation. Other arrays replace inherited arrays; mappings merge recursively.

The precedence is CLI, environment, feature settings, shared root settings, defaults. Each shared setting has one root location. The `global` section is rejected, including inside selected suites. Selected `suites` overlays merge before resolution; `--config`, `POLYRUN_CONFIG`, and `--suite` work with all tool commands. `POLYRUN_WORKERS` overrides worker defaults for mutations and existing parallel workers. Root `timeout` also supplies existing worker timeouts; their specific `--worker-timeout` and `POLYRUN_WORKER_TIMEOUT_SEC` remain overrides. Root-level `root` and `command` defaults apply to the new tool commands; existing workers retain their working-directory and command conventions.

`POLYRUN_GRAPH`, `POLYRUN_MUTATION`, and `POLYRUN_QUALITY` enable their corresponding commands with `1`, `true`, `yes`, or `on`; `0`, `false`, `no`, or `off` disable them. `POLYRUN_TIMEOUT` and `POLYRUN_MAX_OUTPUT_BYTES` supply shared environment overrides. Invalid values fail instead of silently selecting another setting.

A command's `--root` selects automatic project configuration discovery. Relative root settings are resolved against that discovery directory or the invoking directory. Output and subject-file paths resolve against the effective root. Source roots and graph state directories must stay inside the project. Changing source scope can invalidate an existing plan; selecting another state directory selects another local index and plan collection.

## Complete settings and validation

Inspect every supported key and effective default without enabling the tool:

    polyrun config graph
    polyrun config mutation
    polyrun config quality.observe
    polyrun config quality.measure
    polyrun config workers
    polyrun validate
    polyrun --suite review config mutation

Root shared settings include `root`, `workers`, `timeout`, `command`, `output`, `max_output_bytes`, `max_input_bytes`, `max_artifact_bytes`, `source_roots`, `source_fallback`, `source_exclude`, `max_nodes`, `max_source_files`, `max_source_file_bytes`, `max_source_bytes`, and `staging`. Activation stays in feature blocks; root defaults never enable a feature. A feature accepts only keys it uses: source and staging settings apply to graph and mutation; workers apply to mutation. `quality` shares execution defaults for observe and measure before their own overrides. Irrelevant feature keys are errors, while shared root defaults are applied only where relevant.

Graph writes `output` in the selected CLI format. Graph also accepts `json`, `calls`, `callers`, `callees`, `control_plane`, and `prove`, in addition to the limits shown above. Configure `prove: true` and a command to run behavioral checks without repeating the command after `--`. `--no-prove` runs syntax checks only. Graph JSON and inspection flags have corresponding `--no-` overrides.

Mutation also accepts `subjects_file`, `observed`, `plan`, `shard`, `total`, and `output`. Mutation limits and worker ceilings are positive configurable values; increasing them is an explicit resource-budget decision. Shard numbering remains one-based. Operators select the built-in rule families; Ruby callers may provide additional operator objects through the runner API.

Unknown keys, malformed types, escaping source/state paths, and nonpositive resource bounds fail validation before execution. Output truncation, process cleanup, unchanged-source checks, symlink rejection, receipt integrity, and key-file exclusions remain invariants. Limits do not turn copied test execution into an OS sandbox.

## Existing per-example quality collection

`quality.spec_quality` accepts the settings documented in [SPEC_QUALITY.md](SPEC_QUALITY.md), including collection filters, thresholds, profiling, sampling, and report gates. Root `source_roots` supplies its `track_under` fallback. The existing environment activation and disable switches still apply; `POLYRUN_SPEC_QUALITY_DISABLE` always prevents collection. `POLYRUN_QUALITY` controls the observe and measure commands, not per-example collection.

The default dedicated spec-quality file provides settings below the main file's `quality.spec_quality` block. An explicitly selected dedicated file overrides the main block, followed by environment and explicit Ruby API overrides. Enabling settings does not install test hooks: use the existing RSpec, Minitest, or Quick integration. Direct graph and mutation Ruby API calls are explicit opt-in; pass a resolved `Polyrun::Config::Tools.resolve` mapping as `settings:` to use the same defaults and validation.

## Pressure settings

Enable [pressure comparisons](QUALITY.md#pressure-comparisons) with `quality.history.enabled` or `--enable`. An explicit `--no-enable` wins. A suite may declare its own series. This sample allows up to 10 percent growth and a maximum of 12 ms for the median of the five sample statistics.

```yaml
quality:
  history:
    enabled: true
    directory: tmp/pressure
    series:
      parse:
        samples: 5
        iterations: 7
        warmups: 1
        metrics:
          wall_ns:
            direction: lower
            scope: stage
            statistic: p95
            relative_bp: 1000
            absolute: 12000000
```

The example shows the defaults for the directory and counts. Use an odd sample count from 5 through 101, 1 through 10,000 iterations and at least one excluded warmup. Each metric requires a direction (`lower` or `higher`), scope (`stage`, `process`, `child`, `orchestrator` or `server`) and statistic (`p95`, `median`, `max` or `total`). Use one observation for a total and exactly the iteration count otherwise. The zero-based percentile index is the nearest integer to (n - 1) times the fraction, with ties rounded up. For seven observations p95 is the maximum.

Allowed units are `wall_ns`, `cpu_ns`, `rss_bytes`, `allocations`, `reads` and `operations_per_second`. Specify `absolute`, `relative_bp` (0 through 10,000 basis points) or both. All configured limits must hold. Higher is better for throughput. With a zero throughput reference, require an absolute floor. Never substitute zero for an unavailable reading.

Use public labels matching `[a-z][a-z0-9_]{0,63}` for IDs, revisions and context labels. The context requires positive integer `load`, `operations_per_iteration` and `concurrency` plus labels for `fixture_revision`, `workload_revision`, `unit`, `runtime`, `runner_class`, `instrumentation_revision`, `clock`, `isolation`, `cache_state` and `collection_mode` (`independent` or `paired`). Use separate series for different loads. Observations and bounds must be integers between 0 and 9007199254740991 inclusive.
