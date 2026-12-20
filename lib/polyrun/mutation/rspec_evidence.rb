# frozen_string_literal: true

module Polyrun
  module Mutation
    module RSpecEvidence
      module_function

      def direct?(command)
        executable, second, third = command
        return false unless executable.is_a?(String)

        case File.basename(executable)
        when "rspec" then true
        when "bundle" then second == "exec" && third == "rspec"
        when "ruby" then second == "-S" && third == "rspec"
        end
      end

      def run(command, selection)
        Dir.mktmpdir do |dir|
          file = File.join(dir, "evidence.json")
          formatter = File.expand_path("rspec_formatter.rb", __dir__)
          command += %w[--format progress] unless command.any? { |arg| arg.start_with?("-f", "--format") }
          result = yield(command + ["--require", formatter, "--format", "Polyrun::Mutation::RSpecFormatter", "--out", file])
          return result unless [0, 1].include?(result["exitstatus"])

          evidence = read(file)
          result.merge!(evidence)
          result["code"] = "INCOMPLETE" unless valid?(evidence, selection, result["exitstatus"])
          result
        end
      end

      def read(file)
        return {} unless File.file?(file) && !File.symlink?(file)

        data = JSON.parse(File.binread(file, 1024))
        data.is_a?(Hash) ? data.slice("selection", "executed_tests", "assertion_failures", "errors") : {}
      rescue JSON::ParserError, TypeError, SystemCallError
        {}
      end

      def valid?(data, selection, status)
        executed, failures, actual = data.values_at("executed_tests", "assertion_failures", "selection")
        data["errors"] == 0 && executed.is_a?(Integer) && executed.positive? &&
          actual.is_a?(String) && actual.match?(/\A[0-9a-f]{64}\z/) && (!selection || selection == actual) &&
          failures.is_a?(Integer) && (status.zero? ? failures.zero? : failures.between?(1, executed))
      end
    end
  end
end
