require "shellwords"

require_relative "ci_shard_hooks"

module Polyrun
  class CLI
    # One CI matrix job = one global shard (POLYRUN_SHARD_INDEX / POLYRUN_SHARD_TOTAL), not +run-shards+
    # workers on a single host. Runs +build-paths+, +plan+ for that shard, then +exec+ of a user command
    # with that shard's paths appended (same argv pattern as +run-shards+ after +--+).
    #
    # With +--shard-processes M+ (or +partition.shard_processes+ / +POLYRUN_SHARD_PROCESSES+), fans out
    # +M+ OS processes on this host, each running a subset of this shard's paths (NxM: +N+ matrix jobs × +M+
    # processes). Child processes get local +POLYRUN_SHARD_INDEX+ / +POLYRUN_SHARD_TOTAL+ (+0..M-1+, +M+);
    # when +N+ > 1, also +POLYRUN_SHARD_MATRIX_INDEX+ / +POLYRUN_SHARD_MATRIX_TOTAL+ for unique coverage fragments.
    #
    # After +--+, prefer **multiple argv tokens** (+bundle+, +exec+, +rspec+, …). A single token that
    # contains spaces is split with +Shellwords+ (not a full shell); exotic quoting differs from +sh -c+.
    module CiShardRunCommand
      include CiShardHooks

      private

      # @return [Array(Hash, Integer)] [manifest, 0] on success, or [nil, exit_code] on failure
      def ci_shard_plan!(plan_argv, config_path, command_label:)
        manifest, code = plan_command_compute_manifest(plan_argv, config_path)
        return [nil, code] if code != 0

        paths = manifest["paths"] || []
        if paths.empty?
          Polyrun::Log.warn "polyrun #{command_label}: no paths for this shard (check shard/total and paths list)"
          return [nil, 2]
        end

        [manifest, 0]
      end

      def ci_shard_local_plan!(paths, workers)
        Polyrun::Partition::Plan.new(
          items: paths,
          total_shards: workers,
          strategy: "round_robin",
          root: Dir.pwd
        )
      end

      def ci_shard_fanout_context(cfg:, manifest:, shard_processes:, cmd:, config_path:)
        plan = ci_shard_local_plan!(manifest.fetch("paths"), shard_processes)
        {
          workers: shard_processes,
          cmd: cmd,
          cfg: cfg,
          plan: plan,
          run_t0: Process.clock_gettime(Process::CLOCK_MONOTONIC),
          parallel: true,
          merge_coverage: false,
          merge_output: nil,
          merge_format: nil,
          config_path: config_path,
          matrix_shard_index: manifest.fetch("shard_index"),
          matrix_shard_total: manifest.fetch("shard_total"),
          worker_timeout_sec: env_worker_timeout_sec(cfg),
          worker_idle_timeout_sec: env_worker_idle_timeout_sec
        }
      end

      def ci_shard_run!(plan_argv, config_path, cmd:, command_label:)
        cfg = Polyrun::Config.load(path: config_path || ENV["POLYRUN_CONFIG"])
        shard_processes, err = ci_shard_parse_shard_processes!(plan_argv, cfg.partition)
        return err if err

        shard_processes, err = ci_shard_normalize_shard_processes(shard_processes)
        return err if err

        manifest, code = ci_shard_plan!(plan_argv, config_path, command_label: command_label)
        return code if code != 0
        return ci_shard_run_single!(cmd, manifest, cfg) if shard_processes == 1

        ctx = ci_shard_fanout_context(
          cfg: cfg, manifest: manifest, shard_processes: shard_processes, cmd: cmd, config_path: config_path
        )
        Polyrun::Log.warn "polyrun #{command_label}: #{manifest.fetch("paths").size} path(s) → #{shard_processes} process(es) on this host (NxM: matrix jobs × local processes)"
        ci_shard_run_fanout!(ctx)
      end

      # Runner-agnostic matrix shard: +polyrun ci-shard-run [plan options] -- <command> [args...]+
      # Paths for this shard are appended after the command (like +run-shards+).
      def cmd_ci_shard_run(argv, config_path)
        sep = argv.index("--")
        unless sep
          Polyrun::Log.warn "polyrun ci-shard-run: need -- before the command (e.g. ci-shard-run -- bundle exec rspec)"
          return 2
        end

        plan_argv = argv[0...sep]
        cmd = argv[(sep + 1)..].map(&:to_s)
        if cmd.empty?
          Polyrun::Log.warn "polyrun ci-shard-run: empty command after --"
          return 2
        end
        cmd = Shellwords.split(cmd.first) if cmd.size == 1 && cmd.first.include?(" ")

        ci_shard_run!(plan_argv, config_path, cmd: cmd, command_label: "ci-shard-run")
      end

      # Same as +ci-shard-run -- bundle exec rspec+ with an optional second segment for RSpec-only flags:
      # +polyrun ci-shard-rspec [plan options] [-- [rspec args]]+
      def cmd_ci_shard_rspec(argv, config_path)
        sep = argv.index("--")
        plan_argv = sep ? argv[0...sep] : argv
        rspec_argv = sep ? argv[(sep + 1)..] : []

        ci_shard_run!(plan_argv, config_path, cmd: ["bundle", "exec", "rspec", *rspec_argv], command_label: "ci-shard-rspec")
      end

      # Same as +ci-shard-run -- bundle exec sus+ with an optional second segment for Sus-only flags:
      # +polyrun ci-shard-sus [plan options] [-- [sus args]]+
      def cmd_ci_shard_sus(argv, config_path)
        sep = argv.index("--")
        plan_argv = sep ? argv[0...sep] : argv
        sus_argv = sep ? argv[(sep + 1)..] : []

        ci_shard_run!(plan_argv, config_path, cmd: ["bundle", "exec", "sus", *sus_argv], command_label: "ci-shard-sus")
      end
    end
  end
end
