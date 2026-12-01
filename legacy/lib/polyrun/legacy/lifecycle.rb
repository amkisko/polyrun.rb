module Polyrun
  module Legacy
    module Lifecycle
      PHASES = %w[before_suite after_suite before_shard after_shard before_worker after_worker].freeze

      module_function

      def prepare(argv, config)
        dry_run = false
        parser = OptionParser.new do |flags|
          flags.banner = "Usage: polyrun prepare [--dry-run]"
          flags.on("--dry-run", "Display the planned commands") { dry_run = true }
        end
        return 0 unless Options.parse(parser, argv)
        raise ArgumentError, parser.banner unless argv.empty?

        prepare_steps(config, dry_run, true)
      end

      def prepare_steps(config, dry_run, report)
        settings = config.section("prepare")
        recipe = settings["recipe"] || "default"
        directory = File.expand_path(settings["rails_root"] || ".")
        actions = prepare_actions(settings, recipe)
        environment = settings.fetch("env", {})
        raise ArgumentError, "prepare.env must be a mapping" unless environment.is_a?(Hash)

        Compat.load_json if report
        status = dry_run ? 0 : run_steps(actions, environment, directory, true)
        if status == 0 && report
          puts JSON.generate({"recipe" => recipe, "dry_run" => dry_run, "executed" => !dry_run, "actions" => actions})
        end
        status
      end

      def prepare_actions(settings, recipe)
        case recipe
        when "default" then []
        when "shell"
          steps = scripts(settings["commands"]) + scripts(settings["command"])
          raise ArgumentError, "shell preparation requires a command" if steps.empty?

          steps
        when "assets"
          steps = scripts(settings["command"])
          steps.empty? ? ["bin/rails assets:precompile"] : steps
        else
          raise ArgumentError, "unknown prepare recipe #{recipe.inspect}"
        end
      end

      def hook(argv, config)
        phase = nil
        index, total = ShardEnv.defaults(config.partition)
        parser = OptionParser.new do |flags|
          flags.banner = "Usage: polyrun hook run PHASE [--shard INDEX] [--total N]"
          flags.on("--shard INDEX", "Zero-based shard index") { |value| index = value }
          flags.on("--total N", "Number of shards") { |value| total = value }
        end
        return 0 unless Options.parse(parser, argv)

        phase = argv.last if argv.length == 2 && argv.first == "run"
        raise ArgumentError, parser.banner unless PHASES.include?(phase)

        environment = ShardEnv.for_shard(Options.integer(index, "shard", 0), Options.integer(total, "total", 1))
        environment.merge!("POLYRUN_HOOK" => "1", "POLYRUN_HOOK_PHASE" => phase, "POLYRUN_HOOK_CLI" => "1", "POLYRUN_HOOK_ORCHESTRATOR" => "1")
        run_steps(scripts(config.section("hooks")[phase]), environment, nil, false)
      end

      def scripts(value)
        Array(value).map do |step|
          raise ArgumentError, "shell commands must be strings" unless step.is_a?(String)

          step.strip
        end.reject { |step| step.empty? }
      end

      def run_steps(actions, environment, directory, report)
        children = []
        actions.each do |script|
          pid = fork { exec_script(script, environment, directory, report) }
          children << [pid, 0, nil]
          status = WorkerWait.wait(children, nil)
          return status unless status == 0
        end
        0
      ensure
        WorkerWait.stop(children)
      end

      def exec_script(script, environment, directory, report)
        Process.setpgid(0, 0)
        environment.each { |name, value| ENV[name] = value.to_s }
        Dir.chdir(directory) if directory # rubocop:disable ThreadSafety/DirChdir
        $stdout.reopen($stderr) if report
        exec("sh", "-c", script)
      rescue ArgumentError, SystemCallError => error
        warn "polyrun: #{error.message}"
        exit! 2
      end
    end
  end
end
