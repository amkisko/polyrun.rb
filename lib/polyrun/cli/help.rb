module Polyrun
  class CLI
    module Help
      def print_help
        Polyrun::Log.puts <<~HELP
          usage: polyrun [global options] [<command> | <paths...>]

          With no command, runs parallel tests for the resolved suite: partition.suite when set; else suite inferred from partition.paths_file; else filesystem auto-detect (RSpec under spec/, then Sus when config/sus.rb + test/**/*.rb, then Minitest *_test.rb, then Polyrun Quick). If the first argument is a known subcommand name, it is dispatched. Otherwise, path-like tokens (optionally with run-shards flags such as --workers) shard those files in parallel; see commands below.

          global options:
            -c, --config PATH    polyrun.yml path (or POLYRUN_CONFIG)
            --suite NAME         apply suites.NAME overlay from polyrun.yml (or POLYRUN_SUITE)
            -v, --verbose
            -h, --help

          Trace timing (stderr): DEBUG=1 or POLYRUN_DEBUG=1
          Coverage: POLYRUN_COVERAGE=1 or Covered-style COVERAGE=<report>; (or config/polyrun_coverage.yml + POLYRUN_QUICK_COVERAGE=1); POLYRUN_COVERAGE_DISABLE=1 skips; POLYRUN_COVERAGE_BRANCHES=1 for branch data in fragments; POLYRUN_COVERAGE_VERBOSE=1 for per-worker and merged console summaries
          Benchmark profiles: POLYRUN_BENCH=1 (stdout); JSON sidecar in tmp/benchmarks/; POLYRUN_BENCH_FORMATS=csv,markdown for extra exports; report-benchmark / bench
          Hooks shell output: POLYRUN_HOOKS_VERBOSE=1 or -v / POLYRUN_VERBOSE=1 (or DEBUG); failures always print
          Merge profiling (stderr): POLYRUN_PROFILE_MERGE=1 (or verbose / DEBUG)
          Post-merge formats (run-shards): POLYRUN_MERGE_FORMATS (default: json,lcov,cobertura,console,html,csv,markdown)
          Start skips: POLYRUN_SKIP_PREPARE=1, POLYRUN_SKIP_DATABASES=1 (legacy aliases: POLYRUN_START_SKIP_PREPARE, POLYRUN_START_SKIP_DATABASES); POLYRUN_SKIP_BUILD_SPEC_PATHS=1
          Paths build skip: POLYRUN_SKIP_PATHS_BUILD=1
          Named suite: --suite NAME or POLYRUN_SUITE (see suites: in polyrun.yml)
          Slow merge warning (seconds, default 10; 0 disables): POLYRUN_MERGE_SLOW_WARN_SECONDS
          Failure merge: run-shards --merge-failures (enable failure fragments in test setup); POLYRUN_MERGE_FAILURES=1, POLYRUN_FAILURE_FRAGMENT_DIR, POLYRUN_MERGED_FAILURES_OUT
          Parallel workers: POLYRUN_WORKERS, else top-level workers: in polyrun.yml, else default 5, max 10 (run-shards / parallel-rspec / start). CI local processes per job: POLYRUN_SHARD_PROCESSES or ci-shard --shard-processes (not POLYRUN_WORKERS)
          Coverage config: config/polyrun_coverage.yml overlays inline coverage: in polyrun.yml (formats -> report_formats; directory output_path -> report_output_dir)
          Per-worker wall timeout: --worker-timeout SEC or POLYRUN_WORKER_TIMEOUT_SEC. Exit 124; parent stops remaining workers.
          Per-worker idle timeout: --worker-idle-timeout SEC or POLYRUN_WORKER_IDLE_TIMEOUT_SEC after a progress ping (POLYRUN_WORKER_PING_FILE). Enable pings in test setup. Exit 125. Optional periodic pings: POLYRUN_WORKER_PING_THREAD=1 (POLYRUN_WORKER_PING_INTERVAL_SEC).
          Worker output routing (opt-in): POLYRUN_WORKER_OUTPUT_ROUTING=1 or POLYRUN_WORKER_LOG_DIR; per-shard logs under tmp/polyrun/workers (POLYRUN_WORKER_OUTPUT_PREFIX=0 for log-only)
          Example debug (RSpec, opt-in): POLYRUN_EXAMPLE_DEBUG=1 (print/Rails logging/timeouts); POLYRUN_DEBUG_SQL / DEBUG_SQL; POLYRUN_DEBUG_TRACE / DEBUG_TRACE; DEBUG_PROSOPITE=1
          Sharded formatter compat: silences per-worker seed, summary, and pending lines under POLYRUN_SHARD_* (see docs/SETUP_PROFILE.md)
          Orchestration warnings on process stderr: POLYRUN_ORCHESTRATION_STDERR=1
          Spec quality (opt-in): POLYRUN_SPEC_QUALITY=1; run-shards --merge-spec-quality; merge-spec-quality / report-spec-quality
          Partition timing granularity (default file): POLYRUN_TIMING_GRANULARITY=file|example (experimental; see partition.timing_granularity)
          Partition strategies: round_robin (default, sorted), preserve_order_round_robin (paths-file order), lazy_robin (sorted RR + timing diagnostics), cost_binpack (LPT), hrw. partition.timing_file without strategy implies cost_binpack.

          commands:
            version              print version
            graph                opt-in Ruby graph edits (--enable or graph.enabled); index, inspect, plan, check, apply
            mutate               opt-in mutation testing (--enable or mutation.enabled); configurable subjects, workers, and CI shards
            measure              opt-in command measurements (--enable or quality settings), optional JSON ceilings
            observe              opt-in Ruby call observation (--enable or quality settings); --output PATH required
            pressure             record, compare or diff benchmark results (opt in with quality.history.enabled or --enable)
            property             run or replay a named property (opt in with quality.property.enabled or --enable)
            plan                 emit partition manifest JSON
            prepare              run prepare recipe: default | assets (optional prepare.command overrides bin/rails assets:precompile) | shell (prepare.command required)
            merge-coverage       merge SimpleCov JSON fragments (json/lcov/cobertura/console/html/csv/markdown)
            merge-failures       merge per-shard failure JSONL fragments or RSpec JSON files (jsonl/json/csv/markdown)
            run-shards           fan out N parallel OS processes (POLYRUN_SHARD_*; not Ruby threads); optional --merge-coverage / --merge-failures / --merge-spec-quality
            parallel-rspec       run-shards + merge-coverage (defaults to: bundle exec rspec after --); no start prepare/DB bootstrap
            parallel-minitest    run-shards + merge-coverage (defaults to: bundle exec rails test or ruby -I test after --); no start prepare/DB bootstrap
            parallel-sus         run-shards + merge-coverage (defaults to: bundle exec sus after --); no start prepare/DB bootstrap
            parallel-quick       run-shards + merge-coverage (defaults to: bundle exec polyrun quick after --); no start prepare/DB bootstrap
            start                parallel-rspec; auto-runs prepare (shell/assets) and db:setup-* when polyrun.yml configures them; legacy script/build_spec_paths.rb if paths_build absent
            ci-shard-run         CI matrix: build-paths + plan for POLYRUN_SHARD_INDEX / POLYRUN_SHARD_TOTAL (or config), then run your command with that shard's paths after --; optional --shard-processes M or --workers M (POLYRUN_SHARD_PROCESSES; not POLYRUN_WORKERS) for N×M jobs × processes on this host
            ci-shard-rspec       same as ci-shard-run -- bundle exec rspec; optional --shard-processes / --workers / -- [rspec-only flags]
            ci-shard-sus         same as ci-shard-run -- bundle exec sus; optional --shard-processes / --workers / -- [sus-only flags]
            build-paths          write partition.paths_file from partition.paths_build (same as auto step before plan/run-shards)
            init                 write a starter polyrun.yml or POLYRUN.md from built-in templates (see docs/SETUP_PROFILE.md)
            queue                file-backed batch queue: init (optional --shard/--total etc. as plan, then claim/ack/reclaim/status --json)
            run-queue            init queue and run N workers that claim batches until drained
            quick                quick test runner (describe/with/it, before/after/around, let/subject, expect…to, assert_*; config/polyrun_quick.rb; optional capybara!)
            hook run <phase>     run one shell hook from polyrun.yml hooks: (e.g. before_suite); optional --shard/--total
            report-coverage      write all coverage formats from one JSON file
            report-junit         RSpec JSON or Polyrun testcase JSON → JUnit XML, CSV, or Markdown
            report-timing        slow-file summary from merged timing JSON (text/csv/markdown)
            report-benchmark     benchmark profile export from tmp/benchmarks/profile_*.json
            bench                run performance benchmark specs (same as rake bench_performance)
            merge-timing         merge polyrun_timing_*.json shards
            merge-spec-quality   merge polyrun-spec-quality-fragment-*.jsonl shards
            report-spec-quality  spec quality report from merged JSON (text/json/csv/markdown)
            config               print effective config by dotted path (loaded YAML plus merged prepare.env, resolved partition shard fields, workers)
            validate             check polyrun.yml top-level keys (unknown keys exit 1)
            doctor               print effective config summary (file, suite, start gates, DBs, coverage)
            env                  print shard + database env (see polyrun.yml databases)
            db:setup-template    migrate template DB (PostgreSQL)
            db:setup-shard       CREATE DATABASE shard FROM template (one POLYRUN_SHARD_INDEX)
            db:clone-shards      migrate templates + DROP/CREATE all shard DBs (replaces clone_shard shell scripts)
        HELP
      end
    end
  end
end
