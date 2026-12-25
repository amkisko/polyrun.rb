# frozen_string_literal: true

require_relative "comparison"

module Polyrun
  module Benchmark
    module Pressure
      class Paired
        def initialize(series, options)
          @series, @options = series, options
          @metrics = options.fetch("metrics")
          @comparison = Comparison.new(@metrics)
        end

        def run(revisions, counts, &probe)
          data = {"series" => @series, "revisions" => revisions, "policy" => @metrics, "policy_digest" => Quality::Evidence.digest(@metrics), "batches" => []}
          first = batch(0, &probe)
          data["batches"] << first
          data.merge!(identity)
          counts["pairs"] = @options["samples"]
          counts["confirmations"] = 0
          unless first["failures"].empty?
            confirm(data, counts, &probe)
          end
          raise History::Rejected.new("inconclusive", "INCOMPLETE", data) unless first["uncertain"].empty?

          data
        end

        private

        def confirm(data, counts, &probe)
          first = data["batches"].first
          second = confirmation_batch(data, &probe)
          data["batches"] << second
          counts["confirmations"] = second["order"].size
          data["failures"] = first["failures"] & second["failures"]
          raise History::Rejected.new("regression", "FAIL", data) unless data["failures"].empty?

          raise History::Rejected.new("inconclusive", "INCOMPLETE", data)
        end

        def identity
          {"protocol_digest" => @history.protocol_digest, "context" => @history.protocol["context"], "digest" => @digest}
        end

        def confirmation_batch(data, &probe)
          batch(1, &probe)
        rescue History::Rejected => e
          raise History::Rejected.new(e.message, e.status, data.merge(e.data))
        end

        def batch(offset)
          rows = {"baseline" => [], "candidate" => []}
          order = Array.new(@options["samples"]) do |index|
            sides = (index + offset).even? ? rows.keys : rows.keys.reverse
            sides.each { |side| rows[side] << observation(yield(side, index), index) }
            sides.first
          end
          summaries = rows.transform_values { |samples| @history.batch_statistics(samples) }
          result = {"order" => order, "metrics" => {}, "failures" => [], "uncertain" => []}
          @metrics.each do |name, rule|
            before, after = summaries.values.map { |s| s.fetch(name) }
            result["metrics"][name] = summarize(name, before, after, rule, result)
          end
          result
        end

        def observation(row, index)
          raise ArgumentError unless row.is_a?(Hash) && row.keys.sort == %w[context correct digest metrics warmups_completed]
          raise ArgumentError unless row["digest"].is_a?(String) && /\A[0-9a-f]{64}\z/.match?(row["digest"])
          raise History::Rejected.new("missing_observations", "INCOMPLETE") unless row["warmups_completed"].eql?(@options["warmups"])

          @history ||= History.new(series: @series, context: row["context"], paired: true, **@options.transform_keys(&:to_sym))
          @comparison.compatible!(@history.protocol, @history.protocol.merge("context" => row["context"]))
          @digest ||= row["digest"]
          raise History::Rejected.new("incorrect_workload", "FAIL") unless @digest == row["digest"]

          row.slice("metrics", "correct").merge("index" => index)
        end

        def summarize(name, before, after, rule, result)
          data = {"baseline" => before, "candidate" => after}
          pairs = before["statistics"].zip(after["statistics"])
          data["differences"] = pairs.map { |a, b| b - a }
          checks = @comparison.evaluate(before["median"], after["median"], rule)
          data["median_ratio"] = checks["ratio"] if checks["ratio"]
          if (absolute = checks["absolute"])
            data["absolute"] = absolute
            result["failures"] << "#{name}.absolute" unless absolute["pass"]
          end
          relative(name, rule, pairs, data, result) if rule.key?("relative_bp")
          data
        end

        def margin_interval(pairs, bp, lower)
          pairs.map { |a, b| lower ? 10_000 * b - (10_000 + bp) * a : (10_000 - bp) * a - 10_000 * b }.minmax
        end

        def relative(name, rule, pairs, data, result)
          lower = rule["direction"] == "lower"
          if !lower && !rule.key?("absolute") && pairs.any? { |a, _| a.zero? }
            result["uncertain"] << name
            return
          end
          low, high = margin_interval(pairs, rule["relative_bp"], lower)
          data["margin_interval"] = [low.to_s, high.to_s]
          if low.positive?
            result["failures"] << "#{name}.relative"
          elsif high.positive?
            result["uncertain"] << name
          end
        end
      end
    end
  end
end
