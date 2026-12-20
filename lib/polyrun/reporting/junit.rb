# frozen_string_literal: true

require "cgi"
require "json"
require_relative "../error"

module Polyrun
  module Reporting
    # JUnit XML for CI (replaces rspec_junit_formatter) — stdlib only.
    #
    # Input JSON may be:
    # - **RSpec JSON** — output of +rspec --format json --out rspec.json+ (+examples+ array).
    # - **Polyrun canonical** — +{ "name" => "...", "testcases" => [ ... ] }+ (see +emit_xml+).
    #
    # Each testcase hash supports: +classname+, +name+, +time+, +status+ (+passed+, +failed+, +pending+/+skipped+),
    # and optional +failure+ => +{ "message" => "...", "body" => "..." }+.
    module Junit
      module_function

      def junit_rspec_example_to_case(ex)
        status = (ex["status"] || "unknown").to_s
        file = ex["file_path"].to_s.delete_prefix("./")
        tc = {
          "classname" => file.empty? ? "rspec" : file,
          "name" => (ex["full_description"] || ex["description"] || ex["id"]).to_s,
          "time" => duration_seconds(ex.fetch("run_time", ex["time"])),
          "status" => status
        }
        if status == "failed" || status == "error"
          tc["failure"] = junit_rspec_failure_hash(ex)
        end
        tc
      end

      def junit_rspec_failure_hash(ex)
        e = ex["exception"]
        if e.is_a?(Hash)
          e = string_keys(e)
          {
            "message" => e["message"].to_s,
            "body" => Array(e["backtrace"]).join("\n")
          }
        else
          {"message" => ex["status"].to_s, "body" => ""}
        end
      end

      def from_polyrun_hash(data)
        cases = Array(data["testcases"])
        total = cases.sum { |row| (row["time"] || row[:time] || 0).to_f }
        raise Polyrun::Error, "invalid suite duration" unless total.finite?

        {
          "name" => (data["name"] || data["testsuite_name"] || "tests").to_s,
          "hostname" => (data["hostname"] || hostname).to_s,
          "testcases" => cases
        }
      end

      def hostname
        require "socket"
        Socket.gethostname
      rescue
        "localhost"
      end

      def string_keys(row)
        return row unless row.any? { |key, _| !key.is_a?(String) }

        normalized = row.transform_keys(&:to_s)
        raise Polyrun::Error, "ambiguous JUnit fields" if normalized.size != row.size

        normalized
      end
      private_class_method :string_keys

      def status_counts(cases)
        counts = Hash.new(0)
        cases.each { |testcase| counts[status_of(testcase)] += 1 }
        counts
      end
      private_class_method :status_counts

      def status_of(c)
        s = (c["status"] || c[:status] || "passed").to_s
        return "skipped" if s == "pending"

        s
      end

      def format_float(x)
        format("%.6f", x.to_f)
      end

      def esc(s)
        value = s.to_s
        invalid = /[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]/
        value = value.gsub(invalid, "�") if value.match?(invalid)
        value.match?(/[<>&"']/) ? CGI.escapeHTML(value) : value
      end
    end
  end
end

require_relative "junit_input"
require_relative "junit_emit"
require_relative "junit_report"
require_relative "junit_publication"
