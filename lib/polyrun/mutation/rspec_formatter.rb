# frozen_string_literal: true

require "json"
require "digest"

module Polyrun
  module Mutation
    class RSpecFormatter
      RSpec::Core::Formatters.register self, :example_started, :dump_summary

      # An expectation in a before/after hook has the same exception class as a test failure.
      module Body
        def instance_exec(*args, &block)
          return super unless RSpec.current_scope == :example && args.first.equal?(RSpec.current_example)

          example = RSpec.current_example
          example.metadata[:polyrun_executed] = true
          begin
            super
          rescue RSpec::Expectations::ExpectationNotMetError => error
            example.metadata[:polyrun_assertion] = error
            raise
          end
        end
      end

      def initialize(output)
        @output = output
      end

      def example_started(notification)
        notification.example.example_group_instance&.extend(Body)
      end

      def dump_summary(summary)
        executed = summary.examples.select { |example| example.metadata[:polyrun_executed] && example.execution_result.status != :pending }
        assertions = summary.failed_examples.count do |example|
          example.exception&.equal?(example.metadata[:polyrun_assertion])
        end
        ids = executed.map(&:id).sort
        @output.puts JSON.generate(executed_tests: ids.size, selection: Digest::SHA256.hexdigest(JSON.generate(ids)),
          assertion_failures: assertions, errors: summary.errors_outside_of_examples_count + summary.failure_count - assertions)
      end
    end
  end
end
