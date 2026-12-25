# frozen_string_literal: true

module Polyrun
  class Config
    module History
      ID = /\A[a-z][a-z0-9_]{0,63}\z/
      UNITS = %w[wall_ns cpu_ns rss_bytes allocations reads operations_per_second].freeze
      DEFAULTS = {"samples" => 5, "iterations" => 7, "warmups" => 1}.freeze
      LIMIT = 2**53 - 1

      module_function

      def label?(value)
        value.is_a?(String) && ID.match?(value)
      end

      def errors(settings)
        validate!(settings)
        []
      rescue ArgumentError
        ["invalid quality.history"]
      end

      def validate!(settings)
        raise ArgumentError unless settings.is_a?(Hash) && settings.except("enabled", "directory", "series").empty?
        raise ArgumentError unless [true, false].include?(settings.fetch("enabled", false))

        path = settings.fetch("directory", "tmp/pressure")
        raise ArgumentError unless ToolValidation.relative_path?(path) && !path.include?("\\") && !path.start_with?("~")

        series = settings.fetch("series", {})
        raise ArgumentError unless series.is_a?(Hash)

        series.each do |name, options|
          raise ArgumentError unless label?(name) && options.is_a?(Hash)

          protocol!(DEFAULTS.merge(options))
        end
      end

      def protocol!(options)
        raise ArgumentError unless options.except("metrics", *DEFAULTS.keys).empty?
        raise ArgumentError unless integer?(options["samples"], 5..101) && options["samples"].odd?
        raise ArgumentError unless integer?(options["iterations"], 1..10_000) && integer?(options["warmups"], 1..LIMIT)

        metrics = options["metrics"]
        raise ArgumentError unless metrics.is_a?(Hash) && !metrics.empty?

        metrics.each { |name, rule| validate_metric!(name, rule) }
        options
      end

      def validate_metric!(name, rule)
        raise ArgumentError unless UNITS.include?(name) && rule.is_a?(Hash)
        raise ArgumentError unless rule.except("direction", "scope", "statistic", "relative_bp", "absolute").empty?
        raise ArgumentError unless %w[lower higher].include?(rule["direction"])
        raise ArgumentError unless %w[stage process child orchestrator server].include?(rule["scope"])
        raise ArgumentError unless %w[p95 median max total].include?(rule["statistic"])
        validate_limits!(rule)
      end

      def validate_limits!(rule)
        raise ArgumentError unless rule.key?("absolute") || rule.key?("relative_bp")
        raise ArgumentError if rule.key?("absolute") && !integer?(rule["absolute"], 0..LIMIT)
        raise ArgumentError if rule.key?("relative_bp") && !integer?(rule["relative_bp"], 0..10_000)
      end

      def integer?(value, range)
        value.is_a?(Integer) && range.cover?(value)
      end
    end
  end
end
