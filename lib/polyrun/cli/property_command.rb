# frozen_string_literal: true

module Polyrun
  class CLI
    module PropertyCommand
      EXIT = {"PASS" => 0, "FAIL" => 1, "INVALID" => 2, "INCOMPLETE" => 3}.freeze
      LABEL = /\A[a-z][a-z0-9_]{0,63}\z/

      private

      def cmd_property(argv)
        action = argv.shift
        operation = (action == "replay") ? "property.replay" : "property.run"
        envelope = {"schema" => "polyrun.quality/1", "operation" => operation}
        result = property_request(action, argv, envelope)
        envelope.merge!(result)
        Polyrun::Log.puts JSON.generate(envelope)
        EXIT.fetch(result.fetch("status"))
      end

      def property_request(action, argv, envelope)
        raise ArgumentError unless %w[run replay].include?(action)

        options, flags = property_options(argv)
        select_property!(action, flags, options)
        envelope["run_id"] = flags["run_id"] if flags["run_id"]
        root = File.realpath(flags.fetch("root", Dir.pwd))
        cfg = Config.load(path: ENV["POLYRUN_CONFIG"], root: root)
        settings = Config::Property.settings(cfg, options)
        return property_error("INVALID", "disabled") unless settings["enabled"]

        Config::Faults.select!(settings, cfg.raw.dig("quality", "faults") || {}, flags)
        Config::Property.files!(root, settings.fetch("files"))
        settings.merge!(flags.slice("id", "seed", "kind", "index", "report", "case", "mode"), "operation" => envelope["operation"])
        settings["explicit_steps"] = options.key?("steps")
        dispatch_property(root, flags, settings, envelope)
      rescue ArgumentError, OptionParser::ParseError, Polyrun::Error, Psych::Exception, SystemCallError
        property_error("INVALID", "invalid_request")
      end

      def dispatch_property(root, flags, settings, envelope)
        destination = report_destination(root, flags["output"]) if flags["output"]
        result = run_property_child(root, settings)
        destination ? publish_quality_report(destination, envelope, result) : result
      end

      def report_destination(root, file)
        raise ArgumentError unless Config::ToolValidation.relative_path?(file) && !file.include?("\\")

        path = File.join(root, file)
        parent = File.dirname(path)
        raise ArgumentError unless File.directory?(parent) && File.realpath(parent) == parent
        raise ArgumentError if File.exist?(path) || File.symlink?(path)

        path
      end

      def publish_quality_report(path, envelope, result)
        require_relative "../quality/evidence"
        Quality::Evidence.publish(path, JSON.generate(envelope.merge(result)) + "\n")
        result
      rescue SystemCallError, IOError
        result.merge("status" => "INCOMPLETE", "reason" => "output_failed")
      end

      def property_options(argv)
        settings = {}
        flags = {}
        parser = OptionParser.new do |opts|
          opts.on("--[no-]enable") { |v| settings["enabled"] = v unless settings["enabled"] == false }
          %w[root id seed run-id output report case mode faults].each do |name|
            opts.on("--#{name} VALUE") { |v| assign_option(flags, name, v) }
          end
          %w[cases max-discards steps].each do |name|
            opts.on("--#{name} N") { |v| assign_option(settings, name, decimal(v)) }
          end
          opts.on("--enable-faults") { flags["enable_faults"] = true }
          opts.on("--no-faults") { flags["no_faults"] = true }
          index_options(opts, flags)
          shrink_options(opts, settings)
        end
        parser.require_exact = true
        raise ArgumentError unless parser.parse(argv).empty?

        [settings, flags]
      end

      def assign_option(options, name, value)
        key = name.tr("-", "_")
        raise ArgumentError if options.key?(key)

        options[key] = value
      end

      def shrink_options(opts, settings)
        opts.on("--[no-]shrink") { |v| (settings["shrink"] ||= {})["enabled"] = v }
        opts.on("--max-attempts N") { |v| assign_option(settings["shrink"] ||= {}, "max_attempts", decimal(v)) }
      end

      def index_options(opts, flags)
        %w[index example-index].each do |name|
          opts.on("--#{name} N") do |v|
            raise ArgumentError if flags.key?("index")

            flags["kind"] = (name == "index") ? "generated" : "example"
            flags["index"] = decimal(v)
          end
        end
      end

      def decimal(value)
        raise ArgumentError unless value.match?(/\A(?:0|[1-9][0-9]{0,19})\z/)

        Integer(value, 10)
      end

      def select_property!(action, flags, options)
        raise ArgumentError if flags.slice("id", "run_id").values.any? { |id| !LABEL.match?(id) }
        if flags.key?("report") || flags.key?("case")
          return select_evidence!(action, flags, options)
        end
        raise ArgumentError if flags.key?("mode")
        if action == "replay"
          validate_replay!(flags, options)
        else
          raise ArgumentError if flags.key?("index")

          require "securerandom"
          flags["seed"] ||= SecureRandom.random_number(2**64).to_s
        end
        raise ArgumentError if decimal(flags["seed"]) >= 2**64
      end

      def select_evidence!(action, flags, options)
        raise ArgumentError unless action == "replay" && options.except("enabled").empty? && flags.slice("seed", "index").empty?
        raise ArgumentError unless flags.key?("report") != flags.key?("case") && flags.key?("report") == flags.key?("id")

        flags["mode"] ||= "verify"
        allowed = flags["case"] ? %w[verify regression] : %w[verify]
        raise ArgumentError unless allowed.include?(flags["mode"])
      end

      def validate_replay!(flags, options)
        raise ArgumentError unless %w[id index seed].all? { |key| flags.key?(key) }
        raise ArgumentError if flags["index"] > 2**53 - 1 || options.except("enabled", "steps").any?
      end

      def run_property_child(root, settings)
        require_relative "../quality/command"
        command = [RbConfig.ruby, "-I", File.expand_path("../..", __dir__), "-rpolyrun/property/worker",
          "-e", "Polyrun::Property::Worker.main", JSON.generate(settings)]
        result = Quality::Command.call(command, root: root, timeout: settings.fetch("timeout"),
          max_output: settings.fetch("max_output_bytes"))
        return JSON.parse(result["stdout"]) if result["exitstatus"] == 0 && !result["stdout"].empty?

        reason = {122 => "output_limit", 124 => "timeout"}.fetch(result["exitstatus"], "worker_failed")
        property_error("INCOMPLETE", reason, settings.slice("seed", "timeout", "max_output_bytes"))
      rescue JSON::ParserError, SystemCallError, Interrupt
        property_error("INCOMPLETE", "worker_failed", settings.slice("seed"))
      end

      def property_error(status, reason, data = {})
        {"status" => status, "reason" => reason, "counts" => {}, "data" => data}
      end
    end
  end
end
