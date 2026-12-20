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

        output = settings[:output] || File.join(File.dirname(paths.first), "junit.#{extension}")
        check_output(output, paths)
        if paths.size == 1
          name, cases = read(paths.first)
        else
          name = "Polyrun"
          cases = []
          paths.each_with_index { |path, index| cases.concat(read(path, index + 1).last) }
        end
        ReportCommands.write(output, render(name, cases, extension))
      end

      def check_output(output, paths)
        return unless File.exist?(output) || File.symlink?(output)
        raise ArgumentError, "expected a regular output file" unless File.file?(output)
        raise ArgumentError, "output overlaps input" if paths.any? { |path| File.identical?(path, output) }
      end

      def render(name, cases, extension)
        total_time = cases.inject(0.0) { |total, row| total + row["time"].to_f }
        raise ArgumentError, "invalid suite duration" unless total_time.finite?
        return xml(name, cases, total_time) if extension == "xml"

        rows = cases.map { |testcase| testcase.values_at(*HEADERS.take(6)) + [failure(testcase)["message"]] }
        (extension == "csv") ? Table.csv(HEADERS, rows) : Table.markdown(name, HEADERS, rows)
      end

      def xml(name, cases, total_time)
        output = %(<?xml version="1.0" encoding="UTF-8"?>\n)
        output << %(<testsuites name="#{Table.xml(name)}"><testsuite name="#{Table.xml(name)}" #{suite_stats(cases, total_time)}>\n)
        cases.each { |testcase| output << testcase_xml(testcase) }
        output << "</testsuite></testsuites>\n"
      end

      def suite_stats(cases, total_time)
        counters = {"failed" => 0, "error" => 0, "skipped" => 0}
        cases.each do |testcase|
          key = status(testcase)
          counters[key] += 1 if counters.key?(key)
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
