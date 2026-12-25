require "yaml"

module Polyrun
  # Loads polyrun.yml (or path from POLYRUN_CONFIG / --config).
  class Config
    DEFAULT_FILENAMES = %w[polyrun.yml config/polyrun.yml].freeze

    # Parallel worker defaults (+run-shards+, +POLYRUN_WORKERS+); single source with {Resolver} and {Effective}.
    DEFAULT_PARALLEL_WORKERS = 5
    MAX_PARALLEL_WORKERS = 10

    attr_reader :path, :raw, :suite

    def self.load(path: nil, suite: nil, root: Dir.pwd)
      explicit = path && !path.to_s.strip.empty?
      resolved = resolve_path(path, root: root)
      if explicit && !(resolved && File.file?(resolved))
        raise Polyrun::Error, "polyrun config not found: #{path}"
      end

      raw =
        if resolved && File.file?(resolved)
          YAML.safe_load_file(resolved, permitted_classes: [Symbol], aliases: true)
        else
          {}
        end
      raw = {} if raw.nil?
      raise Polyrun::Error, "polyrun config root must be a mapping" unless raw.is_a?(Hash)

      suite_name = (suite.nil? || suite.to_s.strip.empty?) ? ENV["POLYRUN_SUITE"] : suite
      merged, applied = Suite.merge(raw, suite_name)
      Property.unique_keys!(resolved) if merged["quality"].is_a?(Hash) && merged["quality"].keys.intersect?(%w[property history])
      new(path: resolved, raw: merged, suite: applied)
    end

    def self.resolve_path(explicit, root: Dir.pwd)
      return File.expand_path(explicit) if explicit && !explicit.empty?

      DEFAULT_FILENAMES.each do |name|
        full = File.expand_path(name, root)
        return full if File.file?(full)
      end
      nil
    end

    def initialize(path:, raw:, suite: nil)
      @path = path
      @suite = suite
      @raw = raw.freeze
    end

    def partition
      raw["partition"] || raw[:partition] || {}
    end

    def prepare
      raw["prepare"] || raw[:prepare] || {}
    end

    def coverage
      raw["coverage"] || raw[:coverage] || {}
    end

    def databases
      raw["databases"] || raw[:databases] || {}
    end

    # Optional +start:+ block: +prepare+ / +databases+ booleans override auto-detection for +polyrun start+.
    def start_config
      raw["start"] || raw[:start] || {}
    end

    def version
      raw["version"] || raw[:version]
    end

    # Optional +hooks:+ block for +run-shards+ / +parallel-rspec+ / +ci-shard-*+ (see {Hooks}).
    def hooks
      raw["hooks"] || raw[:hooks] || {}
    end

    # Optional +reporting:+ block (merge-failures output paths, etc.).
    def reporting
      raw["reporting"] || raw[:reporting] || {}
    end

    def suites
      raw["suites"] || raw[:suites] || {}
    end
  end
end

require_relative "config/suite"
require_relative "config/resolver"
require_relative "config/effective"
require_relative "config/schema"

require_relative "config/tools"
