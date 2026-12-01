module Polyrun
  module Legacy
    class Configuration
      FILES = %w[polyrun.yml config/polyrun.yml].freeze
      SECTIONS = %w[partition coverage prepare hooks suites].freeze
      TOP_LEVEL = (%w[version workers timeout] + SECTIONS).freeze

      attr_reader :path, :suite

      def initialize(path, suite)
        @path = path || FILES.find { |name| File.file?(name) }
        @suite = suite
        @data = @path ? load_data(@path) : {}
        apply_suite if @suite
      end

      def partition
        section("partition")
      end

      def section(name)
        @data.fetch(name, {})
      end

      def workers
        Options.env_value("POLYRUN_WORKERS", @data.fetch("workers", 1))
      end

      def shard_settings
        settings = {}
        settings[:paths_file] = string_option(partition, "paths_file")
        settings[:globs] = paths_globs
        settings[:strategy] = string_option(partition, "strategy")
        settings[:seed] = partition["seed"]
        settings[:timing] = string_option(partition, "timing_file")
        settings[:worker_timeout] = Options.env_value("POLYRUN_WORKER_TIMEOUT_SEC", @data["timeout"])
        settings
      end

      def paths_globs
        build = partition["paths_build"]
        return [] unless build
        raise ArgumentError, "partition.paths_build must be a mapping" unless build.is_a?(Hash)

        globs = Array(build["all_glob"])
        raise ArgumentError, "all_glob must contain path patterns" unless globs.all? { |glob| glob.is_a?(String) }

        globs
      end

      def value(dotted)
        case dotted
        when "workers" then workers
        when "partition.shard_index" then ShardEnv.defaults(partition).first.to_i
        when "partition.shard_total" then ShardEnv.defaults(partition).last.to_i
        else
          dotted.split(".").inject(@data) { |value, key| value.is_a?(Hash) ? value[key] : nil }
        end
      end

      def unsupported_keys
        @data.keys.sort - TOP_LEVEL
      end

      private

      def load_data(path)
        data = (File.extname(path) == ".json") ? Compat.read_json(path) : (YamlData.read(path) || {})
        raise ArgumentError, "expected a configuration object" unless data.is_a?(Hash)

        validate_sections(data)
        data
      rescue ArgumentError => error
        raise ArgumentError, "#{path}: #{error.message}" unless error.message.index("#{path}:") == 0

        raise
      end

      def apply_suite
        overlay = section("suites")[@suite]
        raise ArgumentError, "unknown suite #{@suite.inspect}" unless overlay.is_a?(Hash)

        @data = overlay_hash(@data, overlay)
        validate_sections(@data)
      end

      def overlay_hash(base, overlay)
        combined = base.dup
        overlay.each do |key, value|
          combined[key] = if value.is_a?(Hash) && base[key].is_a?(Hash)
            overlay_hash(base[key], value)
          else
            value
          end
        end
        combined
      end

      def validate_sections(data)
        SECTIONS.each do |name|
          if data.key?(name) && !data[name].is_a?(Hash)
            raise ArgumentError, "#{name} must be a mapping"
          end
        end
      end

      def string_option(section, key)
        value = section[key]
        raise ArgumentError, "partition.#{key} must be a string" if value && !value.is_a?(String)

        value
      end
    end
  end
end
