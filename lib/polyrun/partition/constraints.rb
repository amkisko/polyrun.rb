# frozen_string_literal: true

require_relative "timing_keys"

module Polyrun
  module Partition
    # Hard constraints for plan assignment (spec_queue.md): pins, serial globs.
    # Pins win over serial_glob. First matching pin glob wins.
    class Constraints
      attr_reader :pin_map, :serial_globs, :serial_shard

      # @param pin_map [Hash{String=>Integer}] glob or exact path => shard index
      # @param serial_globs [Array<String>] fnmatch patterns forced to +serial_shard+ (default 0) unless pinned
      # @param root [String] project root for expanding relative paths
      def initialize(pin_map: {}, serial_globs: [], serial_shard: 0, root: nil)
        @pin_map = pin_map.transform_keys(&:to_s).transform_values { |v| Integer(v) }
        @serial_globs = Array(serial_globs).map(&:to_s)
        @serial_shard = Integer(serial_shard)
        @root = root ? File.expand_path(root) : Dir.pwd
      end

      def self.from_hash(h, root: nil)
        h = h.transform_keys(&:to_s) if h.is_a?(Hash)
        return new(root: root) unless h.is_a?(Hash)

        pins = h["pin"] || h["pins"] || {}
        serial = h["serial_glob"] || h["serial_globs"] || []
        raise Polyrun::Error, "partition pins must map paths to shards" unless pins.is_a?(Hash)
        raise Polyrun::Error, "serial_glob must be a list of patterns" unless serial.is_a?(Array) || serial.is_a?(String)

        serial_shard = h["serial_shard"] || 0
        new(
          pin_map: pins,
          serial_globs: serial,
          serial_shard: serial_shard,
          root: root
        )
      end

      # Returns Integer shard index if constrained, or nil if free to place by LPT/HRW.
      # For +path:line+ items (example granularity), also matches pins/globs against the file path only.
      def forced_shard_for(path)
        raw = path.to_s
        absolute = File.expand_path(raw, @root)
        variants = [raw.start_with?("./") ? raw.delete_prefix("./") : raw]
        if raw == absolute
          variants << absolute.delete_prefix(root_prefix) if absolute.start_with?(root_prefix)
        else
          variants << absolute
        end
        if raw.include?(":")
          variants.concat(variants.filter_map { |item| TimingKeys.file_part_for_constraint(item) })
        end

        @pin_map.each do |pattern, shard|
          next if pattern.to_s.empty?

          return shard if variants.any? { |candidate| match_pattern?(pattern, candidate) }
        end
        @serial_globs.each do |pattern|
          return @serial_shard if variants.any? { |candidate| match_pattern?(pattern, candidate) }
        end
        nil
      end

      def any?
        @pin_map.any? || @serial_globs.any?
      end

      private

      def root_prefix
        @root_prefix ||= File.join(File.realpath(@root), "")
      rescue SystemCallError
        @root_prefix = File.join(@root, "")
      end

      def match_pattern?(pattern, candidate)
        pattern = pattern.delete_prefix("./") if pattern.start_with?("./")
        return true if pattern == candidate
        return false unless pattern.match?(/[?*\[{\x5c]/)

        File.fnmatch?(pattern, candidate, File::FNM_PATHNAME | File::FNM_EXTGLOB)
      end
    end
  end
end
