module Polyrun
  module Legacy
    module CoverageFormats
      EXTENSIONS = {
        "json" => ".json", "lcov" => ".lcov", "cobertura" => ".xml", "console" => "-summary.txt",
        "html" => ".html", "csv" => ".csv", "markdown" => ".md"
      }.freeze
      NAMES = %w[json lcov cobertura console html csv markdown].freeze
      HEADERS = %w[path covered relevant line_percent].freeze
      DISPLAY_HEADERS = ["File", "Covered lines", "Counted lines", "Coverage (%)"].freeze

      module_function

      def names(list)
        formats = list.split(",").map { |name| name.strip }.uniq
        if formats.empty? || !(formats - NAMES).empty?
          raise ArgumentError, "choose report formats from #{NAMES.join(", ")}"
        end

        formats
      end

      def render(coverage, format_name)
        case format_name
        when "json" then JSON.generate({"coverage" => coverage}) + "\n"
        when "console" then Merge.console_summary(coverage) + "\n"
        when "lcov" then lcov(coverage)
        when "cobertura" then cobertura(coverage)
        when "csv" then Table.csv(HEADERS, file_rows(coverage))
        when "markdown" then Table.markdown("Polyrun coverage report", DISPLAY_HEADERS, file_rows(coverage))
        when "html" then Table.html("Polyrun coverage report", DISPLAY_HEADERS, file_rows(coverage))
        end
      end

      def lcov(coverage)
        output = ""
        coverage.keys.sort.each do |path|
          raise ArgumentError, "LCOV cannot represent paths containing newlines" if path.index(/[\r\n]/)

          output << "TN:polyrun\nSF:#{path}\n"
          line_hits(coverage[path]).each { |number, count| output << "DA:#{number},#{count}\n" }
          output << "end_of_record\n"
        end
        output
      end

      def cobertura(coverage)
        covered = total = 0
        classes = coverage.keys.sort.map do |path|
          hits = line_hits(coverage[path])
          count = covered_count(hits)
          covered += count
          total += hits.length
          cobertura_class(path, hits, count)
        end
        rate = coverage_rate(covered, total)
        header = %(<?xml version="1.0" encoding="UTF-8"?>\n)
        header << %(<coverage line-rate="#{rate}" branch-rate="0" lines-covered="#{covered}" lines-valid="#{total}" )
        header << %(branches-covered="0" branches-valid="0" complexity="0" timestamp="#{Time.now.to_i}" version="1">\n)
        header << %(<packages><package name="app" line-rate="#{rate}" branch-rate="0" complexity="0"><classes>\n)
        header + classes.join + "</classes></package></packages></coverage>\n"
      end

      def cobertura_class(path, hits, count)
        name = Table.xml(path)
        rate = coverage_rate(count, hits.length)
        lines = hits.map { |number, hits_at_line| %(<line number="#{number}" hits="#{hits_at_line}"/>\n) }
        %(<class name="#{name}" filename="#{name}" line-rate="#{rate}" branch-rate="0" complexity="0"><methods/><lines>\n) +
          lines.join + "</lines></class>\n"
      end

      def file_rows(coverage)
        coverage.keys.sort.map do |path|
          hits = line_hits(coverage[path])
          covered = covered_count(hits)
          [path, covered, hits.length, format("%.2f", coverage_rate(covered, hits.length) * 100)]
        end
      end

      def line_hits(entry)
        hits = []
        entry["lines"].each_with_index { |count, index| hits << [index + 1, count] if Merge.hit_count?(count) }
        hits
      end

      def covered_count(hits)
        hits.count { |_, count| count > 0 }
      end

      def coverage_rate(covered, total)
        (total == 0) ? 0.0 : covered.to_f / total
      end
    end
  end
end
