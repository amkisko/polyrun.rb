# frozen_string_literal: true

module Polyrun
  module Property
    class Check
      def initialize
        @stop = Object.new
        @asserted = false
      end

      def assert(label, predicate)
        invalid unless Property.valid_label?(label)
        @asserted = true
        return true if predicate.equal?(true)
        invalid unless predicate.equal?(false)

        throw @stop, label.to_s.dup.freeze
      end

      def assume(predicate)
        invalid if @asserted
        return true if predicate.equal?(true)
        invalid unless predicate.equal?(false)

        throw @stop, :discard
      end

      def evaluate(callback, input)
        catch(@stop) do
          callback.call(JSON.parse(JSON.generate(input)), self)
          @asserted ? :pass : :no_assertions
        end
      rescue
        :callback_error
      end

      private

      def invalid
        throw @stop, :invalid_callback
      end
    end
  end
end
