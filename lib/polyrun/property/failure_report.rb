# frozen_string_literal: true

module Polyrun
  module Property
    module FailureReport
      COUNTS = %w[planned executed passed failed discarded unrun confirmations].freeze
      FIELDS = %w[id algorithm seed kind index words failure definition_digest context context_digest verification].freeze
      IDENTITY = %w[id seed algorithm verification].freeze

      module_function

      def select(report, id)
        raise ArgumentError unless report.is_a?(Hash) && report.values_at("schema", "operation", "status", "reason") ==
          %w[polyrun.quality/1 property.run FAIL violation]
        data = report["data"]
        raise ArgumentError unless data.is_a?(Hash)

        rows = data.fetch("properties", [data.merge(report.slice("counts", "status", "reason"))])
        validate_rows!(rows, report.fetch("counts"))
        row = rows.find { |r| r["id"] == id }
        raise ArgumentError unless row && row["status"] == "FAIL"

        row.fetch("replay")
      end

      def validate_rows!(rows, total)
        raise ArgumentError unless rows.is_a?(Array) && rows.all? { |row| row.is_a?(Hash) && Property.valid_label?(row["id"]) }
        raise ArgumentError unless rows.map { |row| row["id"] }.uniq.size == rows.size

        rows.each { |row| validate_row!(row) }
        expected = COUNTS.to_h { |key| [key, rows.sum { |row| row["counts"][key] }] }
        raise ArgumentError unless total == expected
      end

      def validate_row!(row)
        counts = row["counts"]
        validate_counts!(counts)
        if row["status"] == "PASS"
          raise ArgumentError unless counts.values_at("failed", "confirmations", "unrun") == [0, 0, 0] && row["reason"] == "ok"
        else
          validate_failure!(row)
        end
      end

      def validate_counts!(counts)
        raise ArgumentError unless counts.is_a?(Hash) && counts.keys.sort == COUNTS.sort
        raise ArgumentError unless counts.values.all? { |n| n.is_a?(Integer) && n >= 0 }
        raise ArgumentError unless counts["executed"] == counts["passed"] + counts["failed"] &&
          counts["planned"] == counts["executed"] + counts["unrun"] && counts["planned"].positive?
      end

      def validate_failure!(row)
        raise ArgumentError unless row.values_at("status", "reason") == %w[FAIL violation] && row["counts"].values_at("failed", "confirmations") == [1, 1]
        replay = row.fetch("replay")
        validate!(replay)
        raise ArgumentError unless row.slice(*IDENTITY) == replay.slice(*IDENTITY)

        passed, discarded = row["counts"].values_at("passed", "discarded")
        if replay["kind"] == "example"
          raise ArgumentError unless discarded.zero? && replay["index"] == passed
        else
          raise ArgumentError unless replay["index"].between?(discarded, passed + discarded)
        end
      end

      def validate!(record)
        raise ArgumentError unless record.is_a?(Hash) && record.keys.sort == FIELDS.sort
        raise ArgumentError unless record["algorithm"] == "draw.1" && record["verification"] == "declared"
        raise ArgumentError unless Property.valid_label?(record["id"]) && %w[example generated].include?(record["kind"])
        validate_draw!(record)
        validate_identity!(record.fetch("failure"), record["id"])
      end

      def validate_draw!(record)
        seed = record["seed"]
        raise ArgumentError unless seed.is_a?(String) && /\A(?:0|[1-9][0-9]{0,19})\z/.match?(seed) && seed.to_i < Draw::RANGE
        raise ArgumentError unless %w[words index].all? { |key| record[key].is_a?(Integer) && record[key] >= 0 }
      end

      def validate_identity!(failure, id)
        raise ArgumentError unless failure.is_a?(Hash) && failure.keys.sort == %w[id kind label] && failure["id"] == id &&
          failure["kind"] == "assertion" && Property.valid_label?(failure["label"])
      end
    end
  end
end
