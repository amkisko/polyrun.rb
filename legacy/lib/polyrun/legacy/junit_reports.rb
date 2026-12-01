module Polyrun
  module Legacy
    module JunitReports
      EXTENSIONS = {"xml" => "xml", "csv" => "csv", "markdown" => "md", "md" => "md"}.freeze
      HEADERS = %w[classname name file line status time message].freeze

      module_function

      def command(argv)
        settings = ReportCommands.arguments(argv, "report-junit", {:format => "xml"}) # rubocop:disable Style/HashSyntax
        return 0 unless settings

        paths = ReportCommands.inputs(settings)
        extension = EXTENSIONS[settings[:format]]
        raise ArgumentError, "choose xml, csv, or markdown for --format" unless extension

        documents = paths.map { |path| read(path) }
        name, cases = documents.first
        if documents.length > 1
          name = "Polyrun"
          cases = []
          documents.each { |document| cases.concat(document.last) }
        end
        output = settings[:output] || File.join(File.dirname(paths.first), "junit.#{extension}")
        ReportCommands.write(output, render(name, cases, extension))
      end

      def read(path)
        document = Compat.read_json(path)
        raise ArgumentError, "#{path}: expected a test report object" unless document.is_a?(Hash)

        if document["testcases"].is_a?(Array)
          name = document["name"] || document["testsuite_name"] || "tests"
          return [name, document["testcases"].select { |testcase| testcase.is_a?(Hash) }]
        end
        if document["examples"].is_a?(Array)
          summary = document["summary"]
          summary = {} unless summary.is_a?(Hash)
          return [summary["summary_line"] || document["name"] || "RSpec", rspec_cases(document["examples"])]
        end

        raise ArgumentError, "#{path}: expected an examples or testcases array"
      end

      def rspec_cases(examples)
        rows = []
        examples.each do |example|
          next unless example.is_a?(Hash)

          file = example["file_path"].to_s.sub(%r{\A\./}, "")
          exception = example["exception"]
          exception = {} unless exception.is_a?(Hash)
          rows << {
            "classname" => file.empty? ? "rspec" : file, "file" => file, "line" => example["line_number"],
            "name" => example["full_description"] || example["description"] || example["id"],
            "status" => example["status"], "time" => example["run_time"] || example["time"],
            "failure" => {"message" => exception["message"], "body" => Array(exception["backtrace"]).join("\n")}
          }
        end
        rows
      end

      def render(name, cases, extension)
        return xml(name, cases) if extension == "xml"

        rows = cases.map { |testcase| testcase.values_at(*HEADERS.take(6)) + [failure(testcase)["message"]] }
        (extension == "csv") ? Table.csv(HEADERS, rows) : Table.markdown(name, HEADERS, rows)
      end

      def xml(name, cases)
        output = %(<?xml version="1.0" encoding="UTF-8"?>\n)
        output << %(<testsuites name="#{Table.xml(name)}"><testsuite name="#{Table.xml(name)}" #{suite_stats(cases)}>\n)
        cases.each { |testcase| output << testcase_xml(testcase) }
        output << "</testsuite></testsuites>\n"
      end

      def suite_stats(cases)
        counters = {"failed" => 0, "error" => 0, "skipped" => 0}
        total_time = 0.0
        cases.each do |testcase|
          key = status(testcase)
          counters[key] += 1 if counters.key?(key)
          total_time += testcase["time"].to_f
        end
        %(tests="#{cases.size}" failures="#{counters["failed"]}" errors="#{counters["error"]}" ) +
          %(skipped="#{counters["skipped"]}" time="#{format("%.6f", total_time)}")
      end

      def testcase_xml(testcase)
        fields = %w[classname name file line].map { |key| %(#{key}="#{Table.xml(testcase[key])}") }
        output = %(<testcase #{fields.join(" ")} time="#{format("%.6f", testcase["time"].to_f)}">)
        case status(testcase)
        when "failed" then output << failure_xml(testcase, "failure")
        when "error" then output << failure_xml(testcase, "error")
        when "skipped" then output << "<skipped/>"
        end
        output << "</testcase>\n"
      end

      def status(testcase)
        (testcase["status"] == "pending") ? "skipped" : testcase["status"]
      end

      def failure(testcase)
        value = testcase["failure"]
        value.is_a?(Hash) ? value : {}
      end

      def failure_xml(testcase, tag)
        details = failure(testcase)
        %(<#{tag} message="#{Table.xml(details["message"] || status(testcase))}">#{Table.xml(details["body"])}</#{tag}>)
      end
    end
  end
end
