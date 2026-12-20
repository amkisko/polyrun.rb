module Polyrun
  module Legacy
    module Timings
      SECONDS = %w[last_seconds min max mean p95].freeze
      COUNTERS = %w[runs failures timeouts].freeze

      module_function

      def read(path)
        data = Compat.read_json(path)
        raise ArgumentError, "#{path}: expected timing data by path" unless data.is_a?(Hash)

        timings = {}
        data.each { |item, entry| timings[item] = normalize(entry) }
        timings
      rescue ArgumentError => error
        raise ArgumentError, "#{path}: #{error.message}" unless error.message.index("#{path}:") == 0

        raise
      end

      def normalize(entry)
        entry = {"last_seconds" => entry} if entry.is_a?(Numeric)
        raise ArgumentError, "timing entries must be numbers or objects" unless entry.is_a?(Hash)

        last = seconds(entry["last_seconds"] || entry["seconds"] || entry["mean"] || 0)
        stats = {"last_seconds" => last}
        %w[min max mean].each { |key| stats[key] = seconds(entry.fetch(key, last)) }
        stats["p95"] = seconds(entry.fetch("p95", stats["max"]))
        COUNTERS.each do |key|
          stats[key] = Options.integer(entry.fetch(key, (key == "runs") ? 1 : 0), key, 0)
        end
        SECONDS.each { |key| stats[key] = 0.0 } if stats["runs"].zero?
        stats
      end

      def seconds(value)
        number = Float(value)
        return number if number.finite? && number >= 0

        raise ArgumentError, "timing seconds must be finite and nonnegative"
      rescue TypeError
        raise ArgumentError, "timing seconds must be a number"
      end

      def weight(stats)
        last = stats["last_seconds"]
        (last > 0) ? last : stats["mean"]
      end

      def merge(paths)
        merged = {}
        paths.each do |path|
          read(path).each do |item, stats|
            previous = merged[item]
            merged[item] = previous ? combine(previous, stats) : stats
          end
        end
        merged
      end

      def combine(left, right)
        combined = {}
        COUNTERS.each { |key| combined[key] = left[key] + right[key] }
        return right.merge(combined) if left["runs"].zero?
        return left.merge(combined) if right["runs"].zero?

        %w[last_seconds max p95].each { |key| combined[key] = [left[key], right[key]].max }
        combined["min"] = [left["min"], right["min"]].min
        combined["mean"] = weighted_mean(left, right, combined["runs"])
        combined
      end

      def weighted_mean(left, right, runs)
        left["mean"] * (left["runs"].to_f / runs) + right["mean"] * (right["runs"].to_f / runs)
      end

      def report(data, limit, format_name)
        ranked = data.sort_by { |path, stats| [-weight(stats), path] }.take(limit)
        case format_name
        when "text", "console", "txt"
          summary(ranked)
        when "csv"
          rows = numbered(ranked) { |stats| stats.values_at(*(SECONDS + COUNTERS)) }
          Table.csv(%w[rank path] + SECONDS + COUNTERS, rows)
        when "markdown", "md"
          rows = numbered(ranked) { |stats| [format("%.4f", weight(stats))] }
          Table.markdown("Polyrun slowest files", %w[rank path seconds], rows)
        else
          raise ArgumentError, "choose text, csv, or markdown for --format"
        end
      end

      def numbered(ranked)
        rows = []
        ranked.each_with_index { |(path, stats), index| rows << [index + 1, path] + yield(stats) }
        rows
      end

      def summary(ranked)
        title = "Polyrun slowest files (by wall time, seconds)"
        return "#{title}\n  (no data)\n" if ranked.empty?

        lines = [title, ""]
        numbered(ranked) { |stats| [weight(stats)] }.each { |row| lines << format("  %2d. %s  %.4f", *row) }
        lines.join("\n") + "\n"
      end
    end
  end
end
