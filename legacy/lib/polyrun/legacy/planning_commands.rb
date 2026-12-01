module Polyrun
  module Legacy
    module PlanningCommands
      module_function

      def plan(argv, config)
        settings = matrix_settings(config)
        parser = matrix_parser("plan", settings)
        return 0 unless Options.parse(parser, argv)

        index, total = shard_numbers(settings)
        partition = matrix_plan(argv, total, settings)
        Compat.load_json
        puts JSON.generate(partition.manifest(index))
        0
      end

      def ci_run(name, argv, suite, config)
        arguments, command = Options.split_command(argv)
        settings = matrix_settings(config)
        settings[:workers] = Options.env_value("POLYRUN_SHARD_PROCESSES", config.partition.fetch("shard_processes", 1))
        parser = matrix_parser(name, settings)
        return 0 unless Options.parse(parser, arguments)

        command = Paths.runner(suite) + (command || []) if suite
        raise ArgumentError, "specify a command after --" if command.nil? || command.empty?

        index, total = shard_numbers(settings)
        paths = matrix_plan(arguments, total, settings, suite).buckets[index] || []
        workers = Options.integer(settings[:workers], "workers", 1)
        return 0 if paths.empty?

        run_ci_workers(command, paths, workers, index, total, settings)
      end

      def run_ci_workers(command, paths, workers, index, total, settings)
        if workers == 1
          settings[:first_index] = index
          RunShards.run_buckets(command, [paths], total, settings)
        else
          settings[:matrix] = [index, total] if total > 1
          RunShards.run_buckets(command, Partition.round_robin(paths, workers), workers, settings)
        end
      end

      def env(argv, config)
        settings = matrix_settings(config)
        parser = OptionParser.new do |flags|
          flags.banner = "Usage: polyrun env [--shard INDEX] [--total N] [--database TEMPLATE]"
          shard_flags(flags, settings)
          flags.on("--database TEMPLATE", "Database name with optional %{shard}") { |value| settings[:database] = value }
        end
        return 0 unless Options.parse(parser, argv)
        raise ArgumentError, parser.banner unless argv.empty?

        index, total = shard_numbers(settings)
        ShardEnv.for_shard(index, total, settings[:database]).sort.each do |name, value|
          quoted = value.index(/\A[\w.%+-]+\z/) ? value : "'" + value.gsub("'") { "'\\''" } + "'"
          puts "export #{name}=#{quoted}"
        end
        0
      end

      def matrix_plan(arguments, total, settings, suite = nil)
        paths = Paths.resolve(settings, arguments, suite)
        raise ArgumentError, "provide test paths, --paths-file, or --paths-glob" if paths.empty?

        Partition::Plan.new(paths, total, settings)
      end

      def matrix_parser(name, settings)
        OptionParser.new do |flags|
          flags.banner = "Usage: polyrun #{name} [options] [PATH ...]"
          shard_flags(flags, settings)
          ShardCommands.partition_flags(flags, settings)
          if settings.key?(:workers)
            flags.on("--shard-processes N", "--workers N", "Processes in this matrix job") { |value| settings[:workers] = value }
            flags.on("--worker-timeout SEC", "Maximum time per worker") { |value| settings[:worker_timeout] = value }
            flags.on("--worker-log-dir DIR", "Write worker logs to this directory") { |value| settings[:worker_log_dir] = value }
          end
        end
      end

      def matrix_settings(config)
        settings = config.shard_settings
        settings[:shard], settings[:total] = ShardEnv.defaults(config.partition)
        settings
      end

      def shard_numbers(settings)
        index = Options.integer(settings[:shard], "shard", 0)
        total = Options.integer(settings[:total], "total", 1)
        raise ArgumentError, "shard_index out of range" if index >= total

        [index, total]
      end

      def shard_flags(flags, settings)
        flags.on("--shard INDEX", "Zero-based shard index") { |value| settings[:shard] = value }
        flags.on("--total N", "Number of shards") { |value| settings[:total] = value }
      end
    end
  end
end
