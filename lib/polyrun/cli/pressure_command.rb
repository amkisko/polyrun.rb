# frozen_string_literal: true

module Polyrun
  class CLI
    module PressureCommand
      ARGUMENTS = {"record" => %w[id input], "compare" => %w[baseline candidate], "diff" => %w[base candidate probe]}.freeze

      private

      def cmd_pressure(argv)
        require_relative "../benchmark/pressure/store"
        action = argv.shift
        envelope = {"schema" => "polyrun.quality/1", "operation" => "pressure.#{ARGUMENTS.key?(action) ? action : "record"}",
                    "counts" => {}, "data" => {}}
        result = pressure_request(action, argv, envelope)
        Polyrun::Log.puts JSON.generate(result)
        PropertyCommand::EXIT.fetch(result["status"])
      rescue Errno::EPIPE, IOError
        3
      end

      def pressure_request(action, argv, envelope)
        flags = pressure_flags(action, argv)
        root = File.realpath(flags.fetch("root", Dir.pwd))
        envelope["run_id"] = flags["run_id"] if flags["run_id"]

        settings = pressure_settings(root)
        unless flags.fetch("enabled", settings["enabled"])
          return envelope.merge("status" => "INVALID", "reason" => "disabled")
        end

        directory = settings.fetch("directory", "tmp/pressure")
        output = pressure_destinations(root, flags, directory)

        options = Config::History::DEFAULTS.merge(settings.dig("series", flags.fetch("series")) || raise(ArgumentError))
        store = Benchmark::Pressure::Store.new(root, directory, flags["series"], options)
        result = pressure_result(action, flags, options, store, root, envelope)
        output ? publish_quality_report(output, envelope, result) : result
      rescue OptionParser::ParseError, Polyrun::Error, Psych::Exception, ArgumentError, KeyError, TypeError
        envelope.merge("status" => "INVALID", "reason" => "invalid_request")
      rescue Interrupt, SystemCallError, IOError
        envelope.merge("status" => "INCOMPLETE", "reason" => "io_failed")
      end

      def pressure_destinations(root, flags, directory)
        paths = flags.slice("output", "profile").transform_values { |v| report_destination(root, v) }
        raise ArgumentError unless paths.values.uniq.size == paths.size
        history = File.join(root, directory)
        paths.each_value do |path|
          raise ArgumentError if path == history || path.start_with?("#{history}/") || history.start_with?("#{path}/")
        end

        flags.merge!(paths)
        paths["output"]
      end

      def pressure_settings(root)
        cfg = Config.load(path: ENV["POLYRUN_CONFIG"], root: root)
        settings = cfg.raw.dig("quality", "history") || {}
        Config::History.validate!(settings)
        settings
      end

      def pressure_flags(action, argv)
        names = ARGUMENTS.fetch(action)
        flags = {}
        parser = OptionParser.new do |opts|
          opts.on("--[no-]enable") { |v| flags["enabled"] = v unless flags["enabled"] == false }
          opts.on("--profile PATH") { |v| assign_option(flags, "profile", v) } if action == "diff"
          (names + %w[series root output run-id]).each do |name|
            opts.on("--#{name} VALUE") { |v| assign_option(flags, name, v) }
          end
        end
        parser.require_exact = true
        raise ArgumentError unless parser.parse(argv).empty? && (names - flags.keys).empty?
        raise ArgumentError if flags.key?("run_id") && !Config::History.label?(flags["run_id"])

        flags
      end

      def pressure_result(action, flags, options, store, root, envelope)
        data = case action
        when "record"
          input = Quality::Evidence.parse(Quality::Evidence.read(flags["input"], root: root))
          record = store.record(flags["id"], input)
          envelope["counts"] = {"samples" => options["samples"]}
          record
        when "diff"
          require_relative "../benchmark/pressure/revisions"
          Benchmark::Pressure::Revisions.new(root, flags, options).run(envelope["counts"])
        when "compare"
          base = store.fetch(flags["baseline"])
          candidate = store.fetch(flags["candidate"])
          envelope["counts"] = {"baseline" => options["samples"], "candidate" => options["samples"]}
          Benchmark::Pressure::Comparison.new(options["metrics"]).compare(base, candidate)
        end
        envelope.merge("status" => "PASS", "reason" => "ok", "data" => data)
      rescue Benchmark::Pressure::History::Rejected => e
        envelope.merge("status" => e.status, "reason" => e.message, "data" => e.data)
      end
    end
  end
end
