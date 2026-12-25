# frozen_string_literal: true

require_relative "history"

module Polyrun
  module Benchmark
    module Pressure
      class Comparison
        def initialize(metrics)
          @metrics = metrics
        end

        def compare(base, candidate)
          raise ArgumentError if base["record_id"] == candidate["record_id"]

          compatible!(base["protocol"], candidate["protocol"])
          rows = metric_rows(base, candidate)
          failures = rows.select { |_, v| v["pass"] == false }.keys
          data = {"series" => base.dig("protocol", "series"), "baseline_id" => base["record_id"], "candidate_id" => candidate["record_id"],
                  "protocol_digest" => base["protocol_digest"], "policy" => @metrics, "policy_digest" => Quality::Evidence.digest(@metrics),
                  "metrics" => rows, "failures" => failures}
          raise History::Rejected.new("zero_reference", "INCOMPLETE", data) if rows.values.any? { |v| v["pass"].nil? }
          raise History::Rejected.new("regression", "FAIL", data) unless failures.empty?

          data
        end

        def compatible!(base, candidate)
          return if base == candidate

          changed = base.keys.reject { |key| base[key] == candidate[key] }
          if changed.delete("context")
            base.fetch("context").each do |key, value|
              changed << "context.#{key}" unless candidate.dig("context", key) == value
            end
          end
          raise History::Rejected.new("incompatible_series", "INVALID", {"changed" => changed})
        end

        def evaluate(before, after, rule)
          lower = rule["direction"] == "lower"
          result = {"difference" => after - before, "pass" => true}
          result["ratio"] = {"numerator" => after, "denominator" => before} unless before.zero?
          if (limit = rule["absolute"])
            result["absolute"] = condition(after, limit, lower)
            result["pass"] = result["absolute"]["pass"]
          end
          if (margin = rule["relative_bp"])
            if before.zero? && !lower
              result["pass"] = nil unless limit
            else
              result["relative"] = condition(after * 10_000, before * (lower ? 10_000 + margin : 10_000 - margin), lower)
              result["pass"] &&= result["relative"]["pass"]
            end
          end
          result
        end

        private

        def metric_rows(base, candidate)
          @metrics.to_h do |name, rule|
            before = base.fetch("summary").fetch(name)
            after = candidate.fetch("summary").fetch(name)
            [name, evaluate(before.fetch("median"), after.fetch("median"), rule).merge("baseline" => before, "candidate" => after)]
          end
        end

        def condition(left, right, lower)
          {"left" => encode(left), "right" => encode(right), "operator" => lower ? "<=" : ">=", "pass" => lower ? left <= right : left >= right}
        end

        def encode(number)
          (number > Config::History::LIMIT) ? number.to_s : number
        end
      end
    end
  end
end
