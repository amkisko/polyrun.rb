# frozen_string_literal: true

module Polyrun
  module Reporting
    module Junit
      STATUSES = %w[passed failed pending skipped error].freeze

      module_function

      def read_document(path, index: nil)
        parse_input(JSON.parse(File.read(path)), index)
      rescue JSON::ParserError
        raise Polyrun::Error, "report-junit: invalid JSON in #{path}"
      rescue Polyrun::Error, SystemCallError => error
        raise Polyrun::Error, "report-junit: #{path}: #{error.message}"
      end

      def parse_input(data, index = nil)
        raise Polyrun::Error, "JUnit input must be a Hash" unless data.is_a?(Hash)
        data = string_keys(data)
        raise Polyrun::Error, "ambiguous JUnit input" if data.key?("examples") && data.key?("testcases")

        if data["examples"].is_a?(Array)
          from_rspec_json(data, index)
        elsif data["testcases"].is_a?(Array)
          cases = data["testcases"].map do |testcase|
            row = validate_case!(testcase)
            seconds = duration_seconds(row["time"])
            row["time"].is_a?(Float) ? row : row.merge("time" => seconds)
          end
          from_polyrun_hash(data.merge("testcases" => cases))
        else
          raise Polyrun::Error,
            'JUnit input: expected top-level "examples" (RSpec JSON) or "testcases" (Polyrun schema)'
        end
      end

      def validate_case!(testcase)
        raise Polyrun::Error, "invalid test case" unless testcase.is_a?(Hash)
        testcase = string_keys(testcase)
        raise Polyrun::Error, "invalid test status" unless STATUSES.include?(testcase["status"].to_s)

        failure = testcase["failure"]
        raise Polyrun::Error, "invalid failure details" unless failure.nil? || failure.is_a?(Hash)

        testcase
      end

      def duration_seconds(value)
        return 0.0 if value.nil?

        seconds = Float(value, exception: false)
        raise Polyrun::Error, "invalid test duration" unless seconds&.finite? && !seconds.negative?

        seconds
      end

      def from_rspec_json(data, index = nil)
        cases = data.fetch("examples").map do |example|
          junit_rspec_example_to_case(validate_case!(example))
        end
        summary = validate_summary!(data.fetch("summary", {}), cases)
        errors = summary.fetch("errors_outside_of_examples_count", 0)
        cases << suite_error(errors, index) if errors.positive?
        name = (summary["summary_line"] || data["name"] || "RSpec").to_s
        from_polyrun_hash("name" => name, "hostname" => hostname, "testcases" => cases)
      end

      def validate_summary!(summary, cases)
        raise Polyrun::Error, "invalid RSpec summary" unless summary.is_a?(Hash)

        summary = string_keys(summary)
        errors = summary.fetch("errors_outside_of_examples_count", 0)
        raise Polyrun::Error, "invalid RSpec error count" unless errors.is_a?(Integer) && errors >= 0

        counts = {"example_count" => cases.size,
                  "failure_count" => cases.count { |entry| entry["status"] == "failed" },
                  "pending_count" => cases.count { |entry| entry["status"] == "pending" }}
        counts.each do |key, count|
          raise Polyrun::Error, "RSpec #{key} disagrees with examples" unless summary.fetch(key, count) == count
        end
        summary
      end

      # RSpec supplies an aggregate, with no per-error test identity.
      def suite_error(count, index)
        name = index ? "RSpec suite (input #{index})" : "RSpec suite"
        message = "#{count} #{(count == 1) ? "error" : "errors"} outside examples"
        {"classname" => "rspec", "name" => name, "time" => 0.0, "status" => "error",
         "failure" => {"message" => message}}
      end
      private_class_method :read_document, :validate_case!, :duration_seconds, :validate_summary!, :suite_error
    end
  end
end
