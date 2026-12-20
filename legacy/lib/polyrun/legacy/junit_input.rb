module Polyrun
  module Legacy
    module JunitReports
      STATUSES = %w[passed failed pending skipped error].freeze

      module_function

      def read(path, index = nil)
        parse(Compat.read_json(path), index)
      rescue ArgumentError => error
        raise ArgumentError, "#{path}: #{error.message}"
      end

      def parse(document, index)
        raise ArgumentError, "expected a test report object" unless document.is_a?(Hash)
        raise ArgumentError, "ambiguous test report" if document.key?("examples") && document.key?("testcases")

        if document["testcases"].is_a?(Array)
          name = document["name"] || document["testsuite_name"] || "tests"
          cases = document["testcases"]
          cases.each { |row| row["time"] = validate_case(row, "time") }
          return [name, cases]
        end
        raise ArgumentError, "expected an examples or testcases array" unless document["examples"].is_a?(Array)

        cases = rspec_cases(document["examples"])
        summary = document.fetch("summary", {})
        errors = validate_summary(summary, cases)
        cases << suite_error(errors, index) if errors > 0
        [summary["summary_line"] || document["name"] || "RSpec", cases]
      end

      def validate_case(row, field)
        raise ArgumentError, "invalid test case" unless row.is_a?(Hash) && STATUSES.include?(row["status"])
        raise ArgumentError, "invalid failure details" unless row["failure"].nil? || row["failure"].is_a?(Hash)

        value = row.fetch(field, row["time"])
        return if value.nil?

        seconds = Float(value)
        raise ArgumentError, "invalid test duration" unless seconds.finite? && seconds >= 0

        seconds
      rescue TypeError
        raise ArgumentError, "invalid test duration"
      end

      def rspec_cases(examples)
        examples.map do |example|
          duration = validate_case(example, "run_time")
          file = example["file_path"].to_s.sub(%r{\A\./}, "")
          row = {
            "classname" => file.empty? ? "rspec" : file, "file" => file, "line" => example["line_number"],
            "name" => example["full_description"] || example["description"] || example["id"],
            "status" => example["status"], "time" => duration
          }
          exception = example["exception"]
          if exception.is_a?(Hash) && %w[failed error].include?(row["status"])
            row["failure"] = {"message" => exception["message"], "body" => Array(exception["backtrace"]).join("\n")}
          end
          row
        end
      end

      def validate_summary(summary, cases)
        raise ArgumentError, "invalid RSpec summary" unless summary.is_a?(Hash)

        errors = summary.fetch("errors_outside_of_examples_count", 0)
        raise ArgumentError, "invalid RSpec error count" unless errors.is_a?(Integer) && errors >= 0

        counts = {"example_count" => cases.size, "failure_count" => 0, "pending_count" => 0}
        cases.each do |row|
          counts["failure_count"] += 1 if row["status"] == "failed"
          counts["pending_count"] += 1 if row["status"] == "pending"
        end
        counts.each do |key, count|
          raise ArgumentError, "RSpec #{key} disagrees with examples" unless summary.fetch(key, count).eql?(count)
        end
        errors
      end

      def suite_error(count, index)
        name = index ? "RSpec suite (input #{index})" : "RSpec suite"
        message = "#{count} #{(count == 1) ? "error" : "errors"} outside examples"
        {"classname" => "rspec", "name" => name, "time" => 0.0, "status" => "error",
         "failure" => {"message" => message}}
      end
    end
  end
end
