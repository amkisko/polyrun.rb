# frozen_string_literal: true

module Polyrun
  module Property
    module Reductions
      def rank(value)
        case kind
        when :integer then [1, (value - 0.clamp(bounds)).abs]
        when :boolean then [1, value ? 1 : 0]
        when :elements then [1, items.index(value)]
        when :text then [value.size + 1, value.each_char.sum { |char| items.index(char) }]
        when :constant then [1, 0]
        when :one_of then nil
        else
          total = [1, 0]
          children(value) do |child, key|
            pair = child.rank(value[key])
            return unless pair

            total[0] += pair[0]
            total[1] += pair[1]
          end
          total
        end
      end

      def reductions(value, &emit)
        case kind
        when :integer then integers(value, &emit)
        when :boolean then yield false if value
        when :elements then items.take(items.index(value)).uniq.each(&emit)
        when :text
          remove_blocks(value, &emit)
          value.each_char.with_index do |char, index|
            items.take(items.index(char)).each { |other| yield replace(value, index, other) }
          end
        when :array, :tuple, :record
          remove_blocks(value, &emit) if kind == :array
          children(value) do |child, key|
            child.reductions(value[key]) { |other| yield replace(value, key, other) }
          end
        end
      end

      private

      def integers(value)
        target = 0.clamp(bounds)
        direction = value <=> target
        return if direction.zero?

        middle = target + direction * ((value - target).abs / 2)
        [target, middle, value - direction].uniq.each { |item| yield item }
      end

      def children(value)
        case kind
        when :array then value.each_index { |index| yield items.first, index }
        when :tuple then items.each_index { |index| yield items[index], index }
        when :record then items.each { |key, child| yield child, key }
        end
      end

      def replace(value, key, other)
        result = value.dup
        result[key] = other
        result
      end

      def remove_blocks(value)
        length = value.size - bounds.begin
        while length.positive?
          0.upto(value.size - length) do |start|
            smaller = value.dup
            smaller.slice!(start, length)
            yield smaller
          end
          length /= 2
        end
      end
    end
  end
end
