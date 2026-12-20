# frozen_string_literal: true

require_relative "../error"

module Polyrun
  module Timing
    # Normalizes scalar or object timing entries for merge and binpack weight lookup.
    module Stats
      STAT_KEYS = %w[last_seconds min max mean p95 runs failures timeouts].freeze

      module_function

      def normalize_entry(value)
        case value
        when Hash
          normalize_hash(value)
        else
          sec = value.to_f
          {
            "last_seconds" => sec,
            "min" => sec,
            "max" => sec,
            "mean" => sec,
            "p95" => sec,
            "runs" => 1,
            "failures" => 0,
            "timeouts" => 0
          }
        end
      end

      # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity -- timing hash key coercion
      def normalize_hash(h)
        out = {}
        sec = h["last_seconds"] || h[:last_seconds] || h["seconds"] || h[:seconds]
        sec = sec.to_f if sec
        mean = (h["mean"] || h[:mean] || sec)&.to_f
        out["last_seconds"] = (sec || mean || 0.0).to_f
        out["min"] = (h["min"] || h[:min] || out["last_seconds"]).to_f
        out["max"] = (h["max"] || h[:max] || out["last_seconds"]).to_f
        out["mean"] = (mean || out["last_seconds"]).to_f
        out["p95"] = (h["p95"] || h[:p95] || out["max"]).to_f
        out["runs"] = count(h, "runs", 1)
        out["failures"] = count(h, "failures", 0)
        out["timeouts"] = count(h, "timeouts", 0)
        if out["runs"].zero?
          out["last_seconds"] = out["min"] = out["max"] = out["mean"] = out["p95"] = 0.0
        end
        out
      end
      # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity

      def count(entry, field, default)
        value = entry.fetch(field) { entry.fetch(field.to_sym, default) }
        number = value.is_a?(String) ? Integer(value, 10, exception: false) : Integer(value, exception: false)
        return number if number && !number.negative? && (value.is_a?(String) || value == number)

        raise Polyrun::Error, "timing #{field} must be a non-negative integer"
      end
      private_class_method :count

      def binpack_weight(entry)
        normalized_weight(normalize_entry(entry))
      end

      def normalized_weight(h)
        h["last_seconds"].positive? ? h["last_seconds"] : h["mean"]
      end

      def weighted_mean(a, b, runs)
        total = a["mean"] * a["runs"] + b["mean"] * b["runs"]
        return total / runs if total.finite?

        ((a["mean"].to_r * a["runs"] + b["mean"].to_r * b["runs"]) / runs).to_f
      end
      private_class_method :weighted_mean

      def merge_entries(a, b)
        merge_normalized(normalize_entry(a), normalize_entry(b))
      end

      def merge_normalized(ha, hb)
        failures = ha["failures"] + hb["failures"]
        timeouts = ha["timeouts"] + hb["timeouts"]
        return hb.merge("failures" => failures, "timeouts" => timeouts) if ha["runs"].zero?
        return ha.merge("failures" => failures, "timeouts" => timeouts) if hb["runs"].zero?

        runs = ha["runs"] + hb["runs"]
        {
          "last_seconds" => [ha["last_seconds"], hb["last_seconds"]].max,
          "min" => [ha["min"], hb["min"]].min,
          "max" => [ha["max"], hb["max"]].max,
          "mean" => weighted_mean(ha, hb, runs),
          "p95" => [ha["p95"], hb["p95"]].max,
          "runs" => runs,
          "failures" => failures,
          "timeouts" => timeouts
        }
      end
    end
  end
end
