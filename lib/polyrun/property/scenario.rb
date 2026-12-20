# frozen_string_literal: true

module Polyrun
  module Property
    module Scenario
      private

      def scenario(index)
        machine = @definition.input
        steps = machine.is_a?(Faults) ? @options : @options.fetch("steps")
        execute = -> { machine.execute(Draw.new(@data["seed"], @definition.id, index, **@limits), steps) }
        outcome, metrics = execute.call
        if machine.is_a?(Faults)
          totals = @data["faults"] ||= {}
          totals.merge!(metrics) { |key, old, new| %w[requested fired].include?(key) ? old + new : new }
        else
          accumulate(metrics)
        end
        return accept("passed") if outcome == :pass
        return result("INCOMPLETE", outcome.to_s) unless outcome.is_a?(Hash)

        @counts["confirmations"] += 1
        return result("INCOMPLETE", "unstable") unless execute.call == [outcome, metrics]

        accept("failed")
        scenario_failure(index, outcome, metrics)
      end

      def scenario_failure(index, outcome, metrics)
        @data["replay"] = @data.slice("id", "seed", "algorithm").merge("index" => index, "kind" => "generated",
          "failure" => outcome.merge("id" => @definition.id))
        if @definition.input.is_a?(Machine)
          @data["replay"].merge!("steps" => @options.fetch("steps"), "step" => metrics["executed_steps"])
        end
        result("FAIL", "violation")
      end

      def accumulate(metrics)
        totals = @data["state"] ||= {}
        metrics&.each do |key, value|
          totals[key] = if value.is_a?(Hash)
            totals.fetch(key, {}).merge(value) { |_, previous, added| previous + added }
          else
            totals.fetch(key, 0) + value
          end
        end
      end
    end
  end
end
