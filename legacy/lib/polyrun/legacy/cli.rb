module Polyrun
  module Legacy
    module CLI
      CONFIG_COMMANDS = %w[
        run-shards parallel-rspec parallel-minitest parallel-sus start plan
        ci-shard-run ci-shard-rspec ci-shard-sus build-paths env config validate doctor prepare hook
      ].freeze

      module_function

      def run(arguments)
        argv = arguments.dup
        options = global_options(argv)
        command = argv.shift
        if CONFIG_COMMANDS.include?(command)
          config = Configuration.new(options[:path], options[:suite])
          return configured(command, argv, config)
        end

        unconfigured(command, argv)
      rescue OptionParser::ParseError, ArgumentError, SystemCallError, NotImplementedError, LoadError => error
        warn "polyrun: #{error.message}"
        (command == "validate") ? 1 : 2
      rescue Interrupt
        130
      end

      def global_options(argv)
        options = {}
        options[:path] = Options.env_value("POLYRUN_CONFIG", nil)
        options[:suite] = Options.env_value("POLYRUN_SUITE", nil)
        if argv.first && !%w[-h --help --version].include?(argv.first)
          OptionParser.new do |flags|
            flags.on("-c", "--config PATH") { |value| options[:path] = value }
            flags.on("--suite NAME") { |value| options[:suite] = value }
          end.order!(argv)
        end
        options
      end

      def configured(command, argv, config)
        case command
        when "run-shards" then ShardCommands.run(command, argv, nil, config)
        when "parallel-rspec", "parallel-minitest", "parallel-sus"
          ShardCommands.run(command, argv, command.sub("parallel-", ""), config)
        when "start" then ShardCommands.run(command, argv, Paths.default_suite(config.partition), config)
        when "plan" then PlanningCommands.plan(argv, config)
        when "ci-shard-run" then PlanningCommands.ci_run(command, argv, nil, config)
        when "ci-shard-rspec", "ci-shard-sus"
          PlanningCommands.ci_run(command, argv, command.sub("ci-shard-", ""), config)
        when "build-paths" then ShardCommands.build_paths(argv, config)
        when "env" then PlanningCommands.env(argv, config)
        when "config" then ConfigCommands.show(argv, config)
        when "validate" then ConfigCommands.validate(argv, config)
        when "doctor" then ConfigCommands.doctor(argv, config)
        when "prepare" then Lifecycle.prepare(argv, config)
        when "hook" then Lifecycle.hook(argv, config)
        end
      end

      def unconfigured(command, argv)
        case command
        when "merge-coverage" then CoverageReports.merge(argv)
        when "report-coverage" then CoverageReports.report(argv)
        when "merge-timing" then ReportCommands.merge_timing(argv)
        when "report-timing" then ReportCommands.report_timing(argv)
        when "merge-failures" then FailureReports.command(argv)
        when "report-junit" then JunitReports.command(argv)
        when "version", "--version"
          puts VERSION
          0
        when nil, "help", "--help", "-h" then help
        else
          raise ArgumentError, "unknown command #{command.inspect}"
        end
      end

      def help
        # rubocop:disable Layout/HeredocIndentation -- Ruby 1.8 compatibility
        puts <<HELP
Usage: polyrun [-c PATH] [--suite NAME] COMMAND [options]

Run tests
  start, run-shards, parallel-rspec, parallel-minitest, parallel-sus
  ci-shard-run, ci-shard-rspec, ci-shard-sus

Prepare and inspect a run
  prepare, hook run, config, validate, doctor
  build-paths, plan, env

Combine and export reports
  merge-coverage, report-coverage, merge-timing, report-timing
  merge-failures, report-junit

Use polyrun COMMAND --help for command options.
HELP
        # rubocop:enable Layout/HeredocIndentation
        0
      end
    end
  end
end
