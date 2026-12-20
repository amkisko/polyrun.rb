# frozen_string_literal: true

require_relative "property/draw"
require_relative "property/generator"
require_relative "property/machine"
require_relative "property/faults"

module Polyrun
  module Property
    ID = /\A[a-z][a-z0-9_]{0,63}\z/
    Definition = ::Data.define(:id, :input, :examples, :callback)

    module_function

    def integer(min:, max:)
      Generator.new(:integer, bounds: interval(min, max, -Draw::SAFE..Draw::SAFE))
    end

    def boolean
      Generator.new(:boolean)
    end

    def constant(value)
      Generator.new(:constant, items: [snapshot(value)])
    end

    def elements(values)
      raise ArgumentError unless values.is_a?(Array) && values.size.between?(1, 4096)

      Generator.new(:elements, items: values.map { |value| snapshot(value) })
    end

    def text(alphabet:, min:, max:)
      chars = alphabet.is_a?(String) ? alphabet.chars : alphabet
      raise ArgumentError unless chars.is_a?(Array) && chars.size.between?(1, 4096)
      raise ArgumentError unless chars.uniq.size == chars.size && chars.all? { |c| c.is_a?(String) && c.size == 1 }

      Generator.new(:text, items: chars.map { |c| snapshot(c) }, bounds: interval(min, max, 0..4096))
    end

    def array(of:, min:, max:)
      Generator.new(:array, items: [of], children: [of], bounds: interval(min, max, 0..4096))
    end

    def tuple(*items)
      raise ArgumentError if items.empty?

      Generator.new(:tuple, items: items, children: items)
    end

    def record(fields)
      raise ArgumentError unless fields.is_a?(Hash) && !fields.empty? && fields.keys.all? { |k| k.is_a?(String) && ID.match?(k) }

      Generator.new(:record, items: fields.sort.to_h, children: fields.values)
    end

    def one_of(*items)
      raise ArgumentError if items.empty?

      Generator.new(:one_of, items: items, children: items)
    end

    def valid_label?(id)
      (id.is_a?(Symbol) || id.is_a?(String)) && ID.match?(id.to_s)
    end

    def check(id, input:, examples: [], &block)
      raise ArgumentError unless valid_label?(id) && block
      raise ArgumentError unless input.is_a?(Generator) && examples.is_a?(Array) && examples.size <= 100_000

      copies = examples.map { |value| snapshot(value) }
      raise ArgumentError unless copies.all? { |value| input.accepts?(value) }

      register(id, input, copies, block)
    end

    def fault_check(id, **options, &work)
      register(id, Faults.new(**options, &work), [], nil)
    end

    def machine(id, **options)
      model = Machine.new(**options)
      yield model
      register(id, model, [], nil)
    end

    def register(id, input, copies, block)
      raise ArgumentError unless valid_label?(id)

      registry = Thread.current[:polyrun_properties]
      raise ArgumentError unless registry && !registry.key?(id.to_s)

      registry[id.to_s] = Definition.new(id.to_s.freeze, input, copies.freeze, block)
    end

    def interval(min, max, domain)
      raise ArgumentError unless [min, max].all? { |v| v.is_a?(Integer) && domain.cover?(v) } && min <= max

      min..max
    end

    def snapshot(value)
      checked = Draw.new("0", "validation", 0).copy(value)
      JSON.parse(JSON.generate(checked), freeze: true)
    rescue Limit
      raise ArgumentError
    end
    private_class_method :register, :interval, :snapshot
  end
end
