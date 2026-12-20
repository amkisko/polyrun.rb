module Polyrun
  module Legacy
    module Merge
      module_function

      def merge_files(paths)
        Compat.load_json
        merged = {}
        paths.each do |path|
          coverage_tables(path).each do |coverage|
            coverage.each do |file, entry|
              target = merged[file] ||= {"lines" => []}
              merge_entry(target, entry, "#{path}: #{file}")
            end
          end
        end
        merged
      end

      def coverage_tables(path)
        contents = File.open(path, "rb") { |input| input.read } # rubocop:disable Style/FileRead
        document = Compat.parse_json(contents)
        tables = []
        if document.is_a?(Hash)
          tables << document["coverage"] if document["coverage"].is_a?(Hash)
          document.each do |name, suite|
            next if name == "coverage" || !suite.is_a?(Hash)

            tables << suite["coverage"] if suite["coverage"].is_a?(Hash)
          end
        end
        raise ArgumentError, "#{path}: expected a coverage object" if tables.empty?

        tables
      rescue JSON::ParserError
        raise ArgumentError, "#{path}: invalid coverage JSON"
      end

      def merge_entry(target, entry, source)
        entry = {"lines" => entry} if entry.is_a?(Array)
        if !entry.is_a?(Hash) || (!entry.key?("lines") && !entry.key?("branches"))
          raise ArgumentError, "#{source}: expected line or branch coverage"
        end

        lines = entry["lines"]
        unless lines.nil? || lines.is_a?(Array)
          raise ArgumentError, "#{source}: expected a line coverage array"
        end

        (lines || []).each_with_index do |hits, index|
          unless hits.nil? || hits == "ignored" || hit_count?(hits)
            raise ArgumentError, "#{source}: invalid count at line #{index + 1}"
          end

          previous = target["lines"][index]
          target["lines"][index] = merge_hits(previous, hits)
        end
        merge_branches(target, entry["branches"])
      end

      def merge_hits(previous, hits)
        return "ignored" if previous == "ignored" || hits == "ignored"
        return previous if hits.nil?
        return hits if previous.nil?

        previous + hits
      end

      def hit_count?(hits)
        hits.is_a?(Integer) && hits >= 0
      end

      def merge_branches(target, incoming)
        return if incoming.nil?

        branches = target["branches"]
        if branches && !incoming.is_a?(branches.class)
          raise ArgumentError, "cannot mix branch records and decision maps"
        end

        case incoming
        when Hash
          merge_branch_map(target["branches"] ||= {}, incoming)
        when Array
          merge_branch_records(target["branches"] ||= [], incoming)
        else
          raise ArgumentError, "expected branch records or a decision map"
        end
      end

      def merge_branch_map(branches, incoming)
        incoming.each do |key, count|
          if count.is_a?(Hash)
            nested = branches[key] ||= {}
            raise ArgumentError, "conflicting branch counts" unless nested.is_a?(Hash)

            count.each { |arm, hits| add_branch_hits(nested, arm, hits) }
          else
            add_branch_hits(branches, key, count)
          end
        end
      end

      def add_branch_hits(counts, key, hits)
        raise ArgumentError, "invalid branch count" unless hit_count?(hits)

        previous = counts.fetch(key, 0)
        raise ArgumentError, "conflicting branch counts" if previous.is_a?(Hash)

        counts[key] = previous + hits
      end

      def merge_branch_records(branches, incoming)
        indexed = {}
        branches.each { |branch| indexed[branch_key(branch)] = branch }
        incoming.each do |branch|
          raise ArgumentError, "invalid branch record" unless branch.is_a?(Hash) && hit_count?(branch["coverage"])

          key = branch_key(branch)
          raise ArgumentError, "incomplete branch record" if key.include?(nil)

          if indexed.key?(key)
            indexed[key]["coverage"] += branch["coverage"]
          else
            indexed[key] = branch.dup
            branches << indexed[key]
          end
        end
      end

      def branch_key(branch)
        branch.values_at("type", "start_line", "end_line")
      end

      def console_summary(coverage)
        covered = total = 0
        coverage.each_value do |entry|
          entry["lines"].each do |hits|
            next unless hit_count?(hits)

            total += 1
            covered += 1 if hits > 0
          end
        end
        percent = (total == 0) ? 100.0 : covered * 100.0 / total
        format("Polyrun coverage: %d/%d lines (%.2f%%)", covered, total, percent)
      end
    end
  end
end
