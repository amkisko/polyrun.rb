# frozen_string_literal: true

module Polyrun
  class Config
    module Property
      DEFAULTS = {
        "enabled" => false, "files" => [], "steps" => 25, "cases" => 100, "max_discards" => 100,
        "max_nodes" => 4096, "max_words" => 16_384, "max_value_bytes" => 65_536,
        "timeout" => 60, "max_output_bytes" => 1_048_576,
        "revisions" => nil, "retain_cases" => false, "case_dir" => nil, "public_fixtures" => [],
        "shrink" => {"enabled" => false, "max_attempts" => 200, "timeout_ms" => 5000}
      }.freeze
      BOUNDS = {"steps" => 1..1000, "cases" => 1..100_000, "max_discards" => 0..100_000, "max_nodes" => 1..4096,
                "max_words" => 1..16_384, "max_value_bytes" => 1..65_536, "timeout" => 1..60,
                "max_output_bytes" => 1..1_048_576, "max_attempts" => 1..10_000, "timeout_ms" => 1..5000}.freeze

      module_function

      def errors(settings, defaults = DEFAULTS)
        return ["quality.property must be a mapping"] unless settings.is_a?(Hash)

        settings.flat_map do |key, value|
          if !defaults.key?(key)
            ["unknown setting quality.property.#{key}"]
          elsif defaults[key].is_a?(Hash)
            errors(value, defaults[key])
          elsif valid?(key, value)
            []
          else
            ["invalid setting quality.property.#{key}"]
          end
        end
      end

      def valid?(key, value)
        case key
        when "enabled", "retain_cases" then value.equal?(true) || value.equal?(false)
        when "revisions"
          value.is_a?(Hash) && value.keys.sort == %w[assertion fixture workload] &&
            value.values.all? { |v| v.is_a?(String) && /\A[a-z][a-z0-9_]{0,63}\z/.match?(v) }
        when "case_dir" then ToolValidation.relative_path?(value)
        when "public_fixtures"
          value.is_a?(Array) && value.size.between?(1, 16) && value.all? { |v| ToolValidation.relative_path?(v) }
        when "files" then files_valid?(value)
        else value.is_a?(Integer) && BOUNDS.fetch(key).cover?(value)
        end
      end

      def files_valid?(value)
        value.is_a?(Array) && value.size.between?(1, 128) && value.uniq.size == value.size &&
          value.all? { |file| ToolValidation.relative_path?(file) && file.end_with?(".rb") && !file.include?("\\") }
      end

      def unique_keys!(path)
        raise Polyrun::Error, "property config too large" if File.size(path) > 16_777_216

        Psych.parse_stream(File.binread(path)).each do |node|
          next unless node.is_a?(Psych::Nodes::Mapping)

          keys = node.children.each_slice(2).map do |key, _|
            raise Polyrun::Error, "property config keys must be scalar" unless key.is_a?(Psych::Nodes::Scalar)

            key.value
          end
          raise Polyrun::Error, "duplicate property config key" unless keys.uniq.size == keys.size
        end
      end

      def settings(cfg, overrides = {}, env: ENV)
        validation = Tools.validate(cfg.raw)
        raise ArgumentError unless validation.empty? && errors(overrides).empty?

        base = cfg.raw.dig("quality", "property") || {}
        settings = Tools.merge(Tools.merge(DEFAULTS, base), overrides)
        raise ArgumentError if overrides.dig("shrink", "max_attempts") && !settings.dig("shrink", "enabled")

        raise ArgumentError if settings["retain_cases"] && !(settings["revisions"] && settings["case_dir"])
        raise ArgumentError if settings["public_fixtures"].any? && !settings["revisions"]

        apply_limits(settings, cfg.raw, env)
      end

      def apply_limits(settings, raw, env)
        limits = Tools.environment("observe", env.slice("POLYRUN_TIMEOUT", "POLYRUN_MAX_OUTPUT_BYTES"))
        %w[timeout max_output_bytes].each do |key|
          values = [settings[key], raw[key], raw.dig("quality", key), limits[key]].compact
          raise ArgumentError unless values.all? { |v| v.finite? && v.positive? }

          settings[key] = values.min
        end
        settings
      end

      def files!(root, files)
        raise ArgumentError if files.empty?

        files.each do |file|
          path = File.join(root, file)
          raise ArgumentError unless File.file?(path) && File.realpath(path) == path && File.size(path) <= 16_777_216
        end
      end
    end
  end
end
