module Polyrun
  module Legacy
    module ShardCommands
      module_function

      def run(name, argv, suite, config)
        arguments, tail = Options.split_command(argv)
        settings = run_settings(config, suite)
        parser = run_parser(name, settings)
        return 0 unless Options.parse(parser, arguments)

        command, explicit = local_arguments(tail, arguments, settings, suite)
        paths = local_paths(tail, explicit, settings, suite)

        workers = Options.integer(settings[:workers], "workers", 1)
        plan = Partition::Plan.new(paths, workers, settings)
        settings[:run_empty] = paths.empty?
        status = start_workers(name, config, command, plan.buckets, workers, settings)
        merge_results(status, settings)
      end

      def run_settings(config, suite)
        settings = config.shard_settings
        settings[:workers] = config.workers
        settings[:merge_coverage] = !!suite
        formats = config.section("coverage")["formats"]
        settings[:coverage_format] = Array(formats).join(",") if formats
        settings
      end

      def start_workers(name, config, command, buckets, workers, settings)
        if name == "start" && !%w[1 true yes].include?(ENV["POLYRUN_SKIP_PREPARE"].to_s.downcase)
          status = Lifecycle.prepare_steps(config, false, false)
          return status unless status == 0
        end

        RunShards.run_buckets(command, buckets, workers, settings)
      end

      def run_parser(name, settings)
        OptionParser.new do |flags|
          flags.banner = "Usage: polyrun #{name} [options] [PATH ...] -- COMMAND [ARG ...]"
          flags.separator "For a command with its own arguments, put paths before the command or use a second --."
          partition_flags(flags, settings)
          flags.on("--workers N", "Number of workers") { |value| settings[:workers] = value }
          flags.on("--worker-timeout SEC", "Maximum time per worker") { |value| settings[:worker_timeout] = value }
          flags.on("--worker-log-dir DIR", "Write worker logs to this directory") { |value| settings[:worker_log_dir] = value }
          flags.on("--[no-]merge-coverage", "Merge coverage after a successful run") { |value| settings[:merge_coverage] = value }
          flags.on("--merge-output FILE", "Merged coverage path") { |value| settings[:coverage_output] = value }
          flags.on("--merge-format LIST", "Merged coverage formats") { |value| settings[:coverage_format] = value }
          flags.on("--merge-failures", "Merge worker failure reports") { settings[:merge_failures] = true }
          flags.on("--merge-failures-output FILE", "Merged failures path") { |value| settings[:failures_output] = value }
          flags.on("--merge-failures-format NAME", "Merged failures format") { |value| settings[:failures_format] = value }
        end
      end

      def local_arguments(tail, explicit, settings, suite)
        if tail.nil?
          raise ArgumentError, "specify a command after --" unless suite

          return [Paths.runner(suite), explicit]
        end
        boundary = tail.index("--")
        return [tail.take(boundary), explicit + tail.drop(boundary + 1)] if boundary
        return [tail, explicit] if suite || !explicit.empty? || settings[:cli_path_source]

        [tail.take(1), tail.drop(1)]
      end

      def local_paths(tail, explicit, settings, suite)
        if !suite && explicit.empty? && Array(tail).include?("--") && !settings[:cli_path_source]
          return []
        end

        paths = Paths.resolve(settings, explicit, suite)
        source = suite || settings[:paths_file] || !settings[:globs].empty?
        raise ArgumentError, "no test paths found" if paths.empty? && source

        paths
      end

      def merge_results(status, settings)
        FailureReports.after_shards(settings) if settings[:merge_failures]
        return status unless status == 0 && settings[:merge_coverage]

        CoverageReports.after_shards(settings[:coverage_output], settings[:coverage_format])
      rescue ArgumentError, SystemCallError => error
        raise if status == 0

        warn "polyrun: #{error.message}"
        status
      end

      def build_paths(argv, config)
        output = config.partition["paths_file"] || "spec/spec_paths.txt"
        globs = []
        parser = OptionParser.new do |flags|
          flags.banner = "Usage: polyrun build-paths [--paths-file FILE] [--glob PATTERN] [PATTERN ...]"
          flags.on("--paths-file FILE", "--output FILE", "Destination path list") { |value| output = value }
          flags.on("--glob PATTERN", "Test file glob (repeatable)") { |value| globs << value }
        end
        return 0 unless Options.parse(parser, argv)

        globs.concat(argv)
        globs = config.paths_globs if globs.empty?
        globs << Paths::SUITE_GLOBS["rspec"] if globs.empty?
        paths = Paths.glob(globs)
        raise ArgumentError, "no test paths found" if paths.empty?

        Compat.write_report(output, paths.join("\n") + "\n")
        puts File.expand_path(output)
        0
      end

      def partition_flags(flags, settings)
        flags.on("--paths-file FILE", "Read paths from a file") do |value|
          settings[:paths_file] = value
          settings[:cli_path_source] = true
        end
        flags.on("--paths-glob PATTERN", "Find paths by glob (repeatable)") do |value|
          settings[:globs] = [] unless settings[:cli_path_source] && !settings[:paths_file]
          settings[:paths_file] = nil
          settings[:globs] << value
          settings[:cli_path_source] = true
        end
        flags.on("--strategy NAME", "Partition strategy") { |value| settings[:strategy] = value }
        flags.on("--timing FILE", "Use a timing report for partition weights") { |value| settings[:timing] = value }
        flags.on("--seed VALUE", "Partition seed") { |value| settings[:seed] = value }
      end
    end
  end
end
