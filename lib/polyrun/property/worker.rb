# frozen_string_literal: true

require_relative "runner"

module Polyrun
  module Property
    module Worker
      module_function

      def run(options)
        Replay.prepare!(options)
        definitions = discover(options.fetch("files"))
        ids = options["id"] ? [options["id"]] : definitions.keys.sort
        return invalid("unknown_property") if ids.empty? || ids.any? { |id| !definitions.key?(id) }

        validate_modes!(ids, definitions, options)
        runners = ids.map { |id| Runner.new(definitions.fetch(id), options) }
        aggregate(runners.map(&:call))
      rescue ArgumentError, KeyError, SystemCallError, TypeError
        invalid("invalid_definition")
      rescue StandardError, LoadError, SyntaxError
        {"status" => "INCOMPLETE", "reason" => "load_error", "counts" => {}, "data" => {}}
      end

      def validate_modes!(ids, definitions, options)
        ids.each do |id|
          input = definitions.fetch(id).input
          raise ArgumentError unless input.is_a?(Faults) == options.key?("events")
          if input.is_a?(Machine)
            raise ArgumentError if options["revisions"] || options.dig("shrink", "enabled") || options["kind"] == "example"
          elsif options["explicit_steps"]
            raise ArgumentError
          end
        end
      end

      def discover(files)
        registry = {}
        Thread.current[:polyrun_properties] = registry
        files.sort.each { |file| load File.expand_path(file) }
        registry
      ensure
        Thread.current[:polyrun_properties] = nil
      end

      def invalid(reason)
        {"status" => "INVALID", "reason" => reason, "counts" => {}, "data" => {}}
      end

      def aggregate(rows)
        priority = %w[INVALID INCOMPLETE FAIL PASS]
        verdict = rows.min_by { |row| priority.index(row.fetch("status")) }
        counts = rows.first.fetch("counts").keys.to_h do |key|
          [key, rows.sum { |row| row.fetch("counts").fetch(key) }]
        end
        data = rows.one? ? rows.first.except("status", "reason", "counts") : {"properties" => rows}
        verdict.slice("status", "reason").merge("counts" => counts, "data" => data)
      end

      def main
        channel = $stdout.dup
        $stdout.reopen($stderr)
        $stdout.sync = true
        options = JSON.parse(ARGV.shift)
        result = run(options)
        channel.write(JSON.generate(result))
        channel.close
        exit! 0
      end
    end
  end
end
