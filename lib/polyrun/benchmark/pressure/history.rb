# frozen_string_literal: true

require_relative "../../quality/evidence"
require_relative "../../config/history"

module Polyrun
  module Benchmark
    module Pressure
      class History
        Rules = Config::History
        COUNTS = %w[load operations_per_iteration concurrency].freeze
        LABELS = %w[fixture_revision workload_revision unit runtime runner_class instrumentation_revision clock isolation cache_state collection_mode].freeze
        ID = Rules::ID

        class Rejected < ArgumentError
          attr_reader :status, :data

          def initialize(reason, status = "INVALID", data = {})
            @status = status
            @data = data
            super(reason)
          end
        end

        attr_reader :protocol_digest, :protocol

        def initialize(series:, context:, iterations:, samples: 5, warmups: 1, metrics: nil, metric: nil, paired: false)
          raise ArgumentError unless Rules.label?(series) && (metric.nil? ^ metrics.nil?)

          @paired = paired
          validate_context(context)
          @metric = metric
          metrics ||= {metric => {"scope" => "process", "direction" => "lower", "statistic" => "p95", "absolute" => 0}}
          options = Rules.protocol!({"metrics" => metrics, "iterations" => iterations, "samples" => samples, "warmups" => warmups})
          options["metrics"] = metrics.transform_values { |v| v.except("relative_bp", "absolute") }
          @protocol = immutable(options.merge("series" => series, "context" => context))
          @protocol_digest = Quality::Evidence.digest(@protocol).freeze
        end

        def record(id:, revision:, protocol_digest:, warmups_completed:, samples:)
          raise ArgumentError if @paired
          raise ArgumentError unless Rules.label?(id) && Rules.label?(revision)
          raise Rejected, "incompatible_series" unless protocol_digest == @protocol_digest
          raise Rejected.new("missing_observations", "INCOMPLETE") unless warmups_completed.eql?(@protocol["warmups"])

          ordered = validate_samples(samples)
          summary = summaries(ordered)
          input = {"protocol" => @protocol, "protocol_digest" => protocol_digest, "revision" => revision,
                   "samples" => ordered, "warmups_completed" => warmups_completed}
          canonical = Quality::Evidence.canonical(input)
          metadata = Quality::Evidence.canonical({"record_id" => id, "summary" => @metric ? summary.fetch(@metric) : summary,
            "content_digest" => Digest::SHA256.hexdigest(JSON.generate(canonical))})
          raw = JSON.generate(canonical.merge(metadata).sort.to_h)
          raise ArgumentError if raw.bytesize > Quality::Evidence::LIMIT

          JSON.parse(raw, freeze: true)
        end

        def batch_statistics(samples)
          raise ArgumentError unless @paired

          summaries(validate_samples(samples))
        end

        private

        def validate_context(context)
          raise ArgumentError unless context.is_a?(Hash) && context.keys.sort == (COUNTS + LABELS).sort
          raise ArgumentError unless COUNTS.all? { |key| Rules.integer?(context[key], 1..Rules::LIMIT) }
          raise ArgumentError unless LABELS.all? { |key| Rules.label?(context[key]) } && context["collection_mode"] == (@paired ? "paired" : "independent")
        end

        def validate_samples(samples)
          raise ArgumentError unless samples.is_a?(Array) && samples.size <= @protocol["samples"]

          missing = samples.size < @protocol["samples"]
          samples.each do |row|
            validate_row(row)
            missing |= missing_values?(row["metrics"])
          end
          ordered = samples.sort { |a, b| a["index"] <=> b["index"] } # rubocop:disable Performance/CompareWithBlock -- measured in history trial 8
          raise ArgumentError unless ordered.map { |row| row["index"] }.uniq.size == ordered.size
          raise Rejected.new("missing_observations", "INCOMPLETE") if missing
          raise Rejected.new("incorrect_workload", "FAIL") unless ordered.all? { |row| row["correct"] }

          ordered
        end

        def validate_row(row)
          raise ArgumentError unless row.is_a?(Hash) && row.size == 3 && row.key?("correct") && row.key?("index") && row.key?("metrics")
          raise ArgumentError unless row["index"].is_a?(Integer) && row["index"].between?(0, @protocol["samples"] - 1)
          raise ArgumentError unless row["correct"].equal?(true) || row["correct"].equal?(false)
        end

        def missing_values?(metrics)
          rules = @protocol["metrics"]
          raise ArgumentError unless metrics.is_a?(Hash)

          missing = metrics.size < rules.size
          metrics.each do |name, values|
            raise ArgumentError unless rules.key?(name)

            count = (rules[name]["statistic"] == "total") ? 1 : @protocol["iterations"]
            raise ArgumentError unless values.is_a?(Array) && values.size <= count
            raise ArgumentError unless values.all? { |v| v.is_a?(Integer) && v.between?(0, Rules::LIMIT) }

            missing ||= values.size < count
          end
          missing
        end

        def summaries(ordered)
          @protocol["metrics"].to_h do |name, rule|
            stats = ordered.map do |row|
              statistic(row["metrics"][name], rule["statistic"])
            end
            sorted = stats.sort
            median = sorted[stats.size / 2]
            [name, {"median" => median, "min" => sorted.first, "max" => sorted.last, "statistics" => stats,
                    "mad" => stats.map { |v| (v - median).abs }.sort![stats.size / 2]}]
          end
        end

        def statistic(values, kind)
          case kind
          when "total" then values.first
          when "max" then values.max
          when "median" then values.sort[values.size / 2]
          when "p95" then values.sort.fetch(((values.size - 1) * 95 + 50) / 100)
          end
        end

        def immutable(value)
          raw = Quality::Evidence.encode(value)
          raise ArgumentError if raw.bytesize > Quality::Evidence::LIMIT

          JSON.parse(raw, freeze: true)
        end
      end
    end
  end
end
