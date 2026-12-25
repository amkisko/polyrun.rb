# rubocop:disable Polyrun/FileLength, Metrics/ClassLength -- CLI dispatch + require wiring
require "optparse"

require_relative "cli/helpers"
require_relative "cli/partition_diagnostics"
require_relative "cli/plan_command"
require_relative "cli/prepare_command"
require_relative "cli/coverage_commands"
require_relative "cli/report_commands"
require_relative "cli/env_commands"
require_relative "cli/database_commands"
require_relative "cli/run_shards_command"
require_relative "cli/run_queue_command"
require_relative "cli/queue_command"
require_relative "cli/timing_command"
require_relative "cli/spec_quality_commands"
require_relative "cli/benchmark_commands"
require_relative "cli/init_command"
require_relative "cli/quick_command"
require_relative "cli/ci_shard_run_parse"
require_relative "cli/ci_shard_run_command"
require_relative "cli/config_command"
require_relative "cli/validate_command"
require_relative "cli/doctor_command"
require_relative "cli/default_run"
require_relative "cli/hooks_command"
require_relative "cli/help"
require_relative "cli/tool_options"
require_relative "cli/graph_command"
require_relative "cli/mutation_command"
require_relative "cli/quality_commands"
require_relative "cli/property_command"
require_relative "cli/pressure_command"

module Polyrun
  class CLI
    CI_SHARD_COMMANDS = {
      "ci-shard-run" => :cmd_ci_shard_run,
      "ci-shard-rspec" => :cmd_ci_shard_rspec,
      "ci-shard-sus" => :cmd_ci_shard_sus
    }.freeze

    # Keep in sync with +dispatch_cli_command_subcommands+ (+when+ branches). Used for implicit path routing.
    DISPATCH_SUBCOMMAND_NAMES = %w[
      graph mutate measure observe property pressure plan prepare merge-coverage merge-failures merge-spec-quality report-coverage report-junit report-timing report-spec-quality report-benchmark bench
      env config merge-timing db:setup-template db:setup-shard db:clone-shards
      run-shards parallel-rspec parallel-minitest parallel-sus parallel-quick start build-paths init queue run-queue quick hook validate doctor
    ].freeze

    # First argv token that is a normal subcommand (not a path); if argv[0] is not here but looks like paths, run implicit parallel.
    IMPLICIT_PATH_EXCLUSION_TOKENS = (
      DISPATCH_SUBCOMMAND_NAMES + CI_SHARD_COMMANDS.keys + %w[help version]
    ).freeze

    include Helpers
    include PartitionDiagnostics
    include PlanCommand
    include PrepareCommand
    include CoverageCommands
    include ReportCommands
    include EnvCommands
    include DatabaseCommands
    include RunShardsCommand
    include RunQueueCommand
    include QueueCommand
    include TimingCommand
    include SpecQualityCommands
    include BenchmarkCommands
    include InitCommand
    include QuickCommand
    include CiShardRunParse
    include CiShardRunCommand
    include ConfigCommand
    include ValidateCommand
    include DoctorCommand
    include DefaultRun
    include HooksCommand
    include Help
    include ToolOptions
    include GraphCommand
    include MutationCommand
    include QualityCommands
    include PropertyCommand
    include PressureCommand

    def self.run(argv = ARGV)
      new.run(argv)
    end

    def run(argv)
      original_suite = ENV["POLYRUN_SUITE"]
      original_config = ENV["POLYRUN_CONFIG"]
      argv = argv.dup
      config_path = parse_global_cli!(argv)
      return config_path if config_path.is_a?(Integer)

      ENV["POLYRUN_CONFIG"] = File.expand_path(config_path) if config_path

      if argv.empty?
        Polyrun::Debug.log_kv(
          command: "(default)",
          cwd: Dir.pwd,
          polyrun_config: config_path,
          argv_rest: [],
          verbose: @verbose
        )
        return dispatch_default_parallel!(config_path)
      end

      if implicit_parallel_run?(argv)
        Polyrun::Debug.log_kv(
          command: "(paths)",
          cwd: Dir.pwd,
          polyrun_config: config_path,
          argv_rest: argv.dup,
          verbose: @verbose
        )
        return dispatch_implicit_parallel_targets!(argv, config_path)
      end

      command = argv.shift

      Polyrun::Debug.log_kv(
        command: command,
        cwd: Dir.pwd,
        polyrun_config: config_path,
        argv_rest: argv.dup,
        verbose: @verbose
      )

      dispatch_cli_command(command, argv, config_path)
    rescue Polyrun::Error => e
      Polyrun::Log.warn "polyrun: #{e.message}"
      2
    ensure
      ENV["POLYRUN_SUITE"] = original_suite
      ENV["POLYRUN_CONFIG"] = original_config
    end

    private

    def parse_global_cli!(argv)
      config_path = ENV["POLYRUN_CONFIG"]
      @verbose = false
      while (a = argv.first) && a.start_with?("-") && a != "--"
        case a
        when "-c", "--config"
          argv.shift
          config_path = argv.shift or break
        when "--suite"
          argv.shift
          name = argv.shift
          raise Polyrun::Error, "--suite requires a name" if name.nil? || name.strip.empty? || name.start_with?("-")

          ENV["POLYRUN_SUITE"] = name
        when /\A--suite=(.*)\z/
          name = Regexp.last_match(1)
          raise Polyrun::Error, "--suite requires a name" if name.strip.empty?

          ENV["POLYRUN_SUITE"] = name
          argv.shift
        when "-v", "--verbose"
          @verbose = true
          ENV["POLYRUN_VERBOSE"] = "1"
          argv.shift
        when "-h", "--help"
          print_help
          return 0
        else
          break
        end
      end
      config_path
    end

    def dispatch_cli_command(command, argv, config_path)
      case command
      when "help"
        print_help
        0
      when "version"
        cmd_version
      else
        dispatch_cli_command_subcommands(command, argv, config_path)
      end
    end

    # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity -- explicit dispatch table
    def dispatch_cli_command_subcommands(command, argv, config_path)
      case command
      when "graph"
        cmd_graph(argv)
      when "mutate"
        cmd_mutate(argv)
      when "measure"
        cmd_measure(argv)
      when "observe"
        cmd_observe(argv)
      when "pressure"
        cmd_pressure(argv)
      when "property"
        cmd_property(argv)
      when "plan"
        cmd_plan(argv, config_path)
      when "prepare"
        cmd_prepare(argv, config_path)
      when "merge-coverage"
        cmd_merge_coverage(argv, config_path)
      when "merge-failures"
        cmd_merge_failures(argv, config_path)
      when "report-coverage"
        cmd_report_coverage(argv)
      when "report-junit"
        cmd_report_junit(argv)
      when "report-timing"
        cmd_report_timing(argv)
      when "env"
        cmd_env(argv, config_path)
      when "config"
        cmd_config(argv, config_path)
      when "validate"
        cmd_validate(argv, config_path)
      when "doctor"
        cmd_doctor(argv, config_path)
      when "merge-timing"
        cmd_merge_timing(argv)
      when "merge-spec-quality"
        cmd_merge_spec_quality(argv)
      when "report-spec-quality"
        cmd_report_spec_quality(argv)
      when "report-benchmark"
        cmd_report_benchmark(argv)
      when "bench"
        cmd_bench(argv)
      when "db:setup-template"
        cmd_db_setup_template(argv, config_path)
      when "db:setup-shard"
        cmd_db_setup_shard(argv, config_path)
      when "db:clone-shards"
        cmd_db_clone_shards(argv, config_path)
      when "run-shards"
        cmd_run_shards(argv, config_path)
      when "parallel-rspec"
        cmd_parallel_rspec(argv, config_path)
      when "parallel-minitest"
        cmd_parallel_minitest(argv, config_path)
      when "parallel-sus"
        cmd_parallel_sus(argv, config_path)
      when "parallel-quick"
        cmd_parallel_quick(argv, config_path)
      when "start"
        cmd_start(argv, config_path)
      when "build-paths"
        cmd_build_paths(config_path)
      when *CI_SHARD_COMMANDS.keys
        send(CI_SHARD_COMMANDS.fetch(command), argv, config_path)
      when "init"
        cmd_init(argv, config_path)
      when "queue"
        cmd_queue(argv)
      when "run-queue"
        cmd_run_queue(argv, config_path)
      when "quick"
        cmd_quick(argv)
      when "hook"
        cmd_hook(argv, config_path)
      else
        Polyrun::Log.warn "unknown command: #{command}"
        2
      end
    end
    # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity

    def cmd_version
      Polyrun::Log.puts "polyrun #{Polyrun::VERSION}"
      0
    end
  end
end
# rubocop:enable Polyrun/FileLength, Metrics/ClassLength
