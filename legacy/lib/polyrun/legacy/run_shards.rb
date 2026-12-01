module Polyrun
  module Legacy
    module RunShards
      module_function

      def run(command, paths, workers)
        settings = {:run_empty => paths.empty?} # rubocop:disable Style/HashSyntax
        run_buckets(command, Partition.round_robin(paths, workers), workers, settings)
      end

      def run_buckets(command, buckets, workers, settings)
        children = []
        raise ArgumentError, "specify a command after --" if command.empty? || command.first.empty?

        timeout = worker_timeout(settings[:worker_timeout])
        logs = log_directory(settings[:worker_log_dir])
        buckets.each_with_index do |shard, index|
          next if shard.empty? && !settings[:run_empty]

          shard_index = index + settings.fetch(:first_index, 0)
          environment = worker_env(shard_index, workers, settings)
          log = logs && File.join(logs, "shard-#{shard_index}.log")
          started = WorkerWait.now if timeout
          pid = fork { run_worker(command, shard, environment, log) }
          children << [pid, shard_index, started]
        end
        WorkerWait.wait(children, timeout)
      ensure
        WorkerWait.stop(children)
      end

      def worker_env(index, workers, settings)
        environment = ShardEnv.for_shard(index, workers)
        environment["POLYRUN_HOOKS_DISABLE"] = "1"
        environment["POLYRUN_FAILURE_FRAGMENTS"] = "1" if settings[:merge_failures]
        if settings[:matrix]
          environment["POLYRUN_SHARD_MATRIX_INDEX"], environment["POLYRUN_SHARD_MATRIX_TOTAL"] = settings[:matrix].map { |value| value.to_s }
        end
        environment
      end

      def run_worker(command, paths, environment, log)
        Process.setpgid(0, 0)
        environment.each { |name, value| ENV[name] = value }
        redirect_worker(log) if log

        executable = command.first
        exec([executable, executable], *(command.drop(1) + paths))
      rescue SystemCallError => error
        warn "polyrun run-shards: #{error.message}"
        exit!(error.is_a?(Errno::ENOENT) ? 127 : 126)
      end

      def worker_timeout(value)
        timeout = Float(value || Options.env_value("POLYRUN_WORKER_TIMEOUT_SEC", 0))
        raise ArgumentError, "worker timeout must be finite and nonnegative" unless timeout.finite? && timeout >= 0

        timeout if timeout > 0
      end

      def log_directory(value)
        directory = value || Options.env_value("POLYRUN_WORKER_LOG_DIR", nil)
        if !directory && %w[1 true yes].include?(ENV["POLYRUN_WORKER_OUTPUT_ROUTING"].to_s.downcase)
          directory = "tmp/polyrun/workers"
        end
        FileUtils.mkdir_p(directory) if directory
        directory
      end

      def redirect_worker(path)
        File.open(path, "w") do |file|
          $stdout.reopen(file)
          $stderr.reopen(file)
        end
      end
    end
  end
end
