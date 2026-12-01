module Polyrun
  module Legacy
    module FailureReports
      DIRECTORY = "tmp/polyrun_failures"
      FRAGMENTS = "polyrun-failure-fragment-*.jsonl"
      HEADERS = %w[id full_description location file_path line_number message exception_class polyrun_shard_index polyrun_shard_total source].freeze
      EXTENSIONS = {"jsonl" => "jsonl", "json" => "json", "csv" => "csv", "markdown" => "md"}.freeze

      module_function

      def command(argv)
        settings = ReportCommands.arguments(argv, "merge-failures", {:format => "jsonl"}) # rubocop:disable Style/HashSyntax
        return 0 unless settings

        merge(ReportCommands.inputs(settings), settings[:output], settings[:format])
      end

      def after_shards(settings)
        directory = Options.env_value("POLYRUN_FAILURE_FRAGMENT_DIR", DIRECTORY)
        paths = Dir.glob(File.join(directory, FRAGMENTS)).sort.select { |path| File.file?(path) }
        return 0 if paths.empty?

        output = settings[:failures_output] || ENV["POLYRUN_MERGED_FAILURES_OUT"]
        merge(paths, output, settings[:failures_format] || "jsonl")
      end

      def merge(paths, output, format_name)
        rows = []
        Compat.load_json
        paths.each { |path| rows.concat(read(path)) }
        extension = EXTENSIONS[format_name]
        raise ArgumentError, "choose jsonl, json, csv, or markdown for --format" unless extension

        output ||= File.join(DIRECTORY, "merged.#{extension}")
        ReportCommands.write(output, render(paths, rows, format_name))
      end

      def read(path)
        return read_jsonl(path) if File.extname(path).downcase == ".jsonl"

        document = Compat.read_json(path)
        unless document.is_a?(Hash) && document["examples"].is_a?(Array)
          raise ArgumentError, "#{path}: expected an RSpec examples array"
        end

        failed = document["examples"].select { |example| example.is_a?(Hash) && example["status"] == "failed" }
        failed.map { |example| failed_example(example) }
      end

      def read_jsonl(path)
        rows = []
        line_number = 0
        File.foreach(path) do |line|
          line_number += 1
          next if line.strip.empty?

          row = Compat.parse_json(line)
          raise ArgumentError, "#{path}: expected an object at line #{line_number}" unless row.is_a?(Hash)

          rows << row
        end
        rows
      rescue JSON::ParserError
        raise ArgumentError, "#{path}: invalid JSON at line #{line_number}"
      end

      def failed_example(example)
        exception = example["exception"]
        exception = {} unless exception.is_a?(Hash)

        row = {}
        %w[id full_description file_path line_number].each { |key| row[key] = example[key] if example[key] }
        if row["file_path"] && row["line_number"]
          row["location"] = "#{row["file_path"]}:#{row["line_number"]}"
        elsif row["full_description"]
          row["location"] = row["full_description"]
        end
        message = exception["message"] || row["full_description"]
        row["message"] = message if message
        row["exception_class"] = exception["class"] if exception["class"]
        row["source"] = "rspec_json"
        row
      end

      def render(paths, rows, format_name)
        case format_name
        when "json"
          meta = {"polyrun_merge" => true, "inputs" => paths.map { |path| File.expand_path(path) }, "failure_count" => rows.size}
          JSON.generate({"meta" => meta, "failures" => rows}) + "\n"
        when "jsonl"
          rows.map { |row| JSON.generate(row) + "\n" }.join
        when "csv"
          Table.csv(HEADERS, rows.map { |row| row.values_at(*HEADERS) })
        when "markdown"
          Table.markdown("Polyrun failure report", HEADERS, rows.map { |row| row.values_at(*HEADERS) })
        end
      end
    end
  end
end
