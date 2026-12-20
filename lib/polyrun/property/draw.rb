# frozen_string_literal: true

require "digest"
require "json"

module Polyrun
  module Property
    class Limit < StandardError
    end

    class Draw
      RANGE = 2**64
      SAFE = 2**53 - 1
      attr_reader :words

      def initialize(seed, id, index, max_words: 16_384, max_nodes: 4096, max_value_bytes: 65_536)
        @prefix = "polyrun.draw.1|#{seed}|#{id}|#{index}|"
        @words = 0
        @max_words = max_words
        @nodes = max_nodes
        @bytes = max_value_bytes
      end

      def choices
        @choices ||= []
      end

      def branch(size)
        pick(size).tap { |index| choices << index }
      end

      def pick(size)
        raise ArgumentError unless size.is_a?(Integer) && size.between?(1, RANGE)

        limit = RANGE - RANGE % size
        loop do
          raise Limit, "max_words" if words >= @max_words

          value = word
          @words += 1
          return value % size if value < limit
        end
      end

      def container(size, keys = [])
        charge(2 + [0, size - 1].max + keys.sum { |k| JSON.generate(k).bytesize + 1 })
      end

      def copy(value, depth = 1)
        raise ArgumentError if depth > 32

        case value
        when Array
          container(value.size)
          value.map { |item| copy(item, depth + 1) }
        when Hash
          raise ArgumentError unless value.keys.all? { |key| string?(key) }

          container(value.size, value.keys)
          value.transform_values { |item| copy(item, depth + 1) }
        else
          scalar(value)
        end
      end

      private

      def word
        Digest::SHA256.digest(@prefix + words.to_s).unpack1("Q>")
      end

      def string?(value)
        value.is_a?(String) && value.valid_encoding? && [Encoding::UTF_8, Encoding::US_ASCII].include?(value.encoding)
      end

      def scalar(value)
        valid = value.nil? || value.equal?(true) || value.equal?(false) ||
          (value.is_a?(Integer) && value.abs <= SAFE) || string?(value)
        raise ArgumentError unless valid
        raise Limit, "max_value_bytes" if value.is_a?(String) && value.bytesize > @bytes

        charge(JSON.generate(value).bytesize)
        value.dup
      end

      def charge(bytes)
        @nodes -= 1
        @bytes -= bytes
        raise Limit, "max_nodes" if @nodes.negative?
        raise Limit, "max_value_bytes" if @bytes.negative?
      end
    end
  end
end
