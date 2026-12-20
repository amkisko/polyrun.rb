# frozen_string_literal: true

require_relative "reductions"

module Polyrun
  module Property
    class Generator
      include Reductions

      attr_reader :kind, :items, :bounds, :depth, :descriptor_size

      def initialize(kind, items: [], bounds: nil, children: [])
        raise ArgumentError unless children.all? { |item| item.is_a?(Generator) }

        @descriptor_size = 1 + children.sum(&:descriptor_size)
        @depth = 1 + (children.map(&:depth).max || 0)
        raise ArgumentError if depth > 32

        @kind = kind
        @items = items.freeze
        @bounds = bounds&.freeze
        freeze
      end

      def descriptor
        raise ArgumentError if descriptor_size > 4096

        children = case kind
        when :record then items.transform_values(&:descriptor)
        when :one_of, :tuple, :array then items.map(&:descriptor)
        else items
        end
        [kind.to_s, bounds && [bounds.begin, bounds.end], children]
      end

      def draw(stream)
        case kind
        when :integer then stream.copy(number(stream))
        when :boolean then stream.copy(stream.pick(2) == 1)
        when :constant then stream.copy(items.first)
        when :elements then stream.copy(items.fetch(stream.pick(items.size)))
        when :one_of then items.fetch(stream.branch(items.size)).draw(stream)
        when :text then stream.copy(Array.new(number(stream)) { items.fetch(stream.pick(items.size)) }.join)
        else draw_collection(stream)
        end
      end

      def accepts?(value)
        case kind
        when :integer then value.is_a?(Integer) && bounds.cover?(value)
        when :boolean then value.equal?(true) || value.equal?(false)
        when :constant, :elements then items.include?(value)
        when :one_of then items.one? { |item| item.accepts?(value) }
        when :text then value.is_a?(String) && bounds.cover?(value.size) && value.each_char.all? { |c| items.include?(c) }
        else accepts_collection?(value)
        end
      end

      private

      def draw_collection(stream)
        case kind
        when :array
          size = number(stream)
          stream.container(size)
          Array.new(size) { items.first.draw(stream) }
        when :tuple
          stream.container(items.size)
          items.map { |item| item.draw(stream) }
        when :record
          stream.container(items.size, items.keys)
          items.transform_values { |item| item.draw(stream) }
        end
      end

      def accepts_collection?(value)
        case kind
        when :array then value.is_a?(Array) && bounds.cover?(value.size) && value.all? { |v| items.first.accepts?(v) }
        when :tuple then value.is_a?(Array) && value.size == items.size && items.each_index.all? { |i| items[i].accepts?(value[i]) }
        when :record
          value.is_a?(Hash) && value.size == items.size && items.all? { |k, item| value.key?(k) && item.accepts?(value[k]) }
        end
      end

      def number(stream)
        bounds.begin + stream.pick(bounds.size)
      end
    end
  end
end
