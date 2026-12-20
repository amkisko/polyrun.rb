# frozen_string_literal: true

require_relative "../../quality/evidence"

module Polyrun
  module Benchmark
    module Pressure
      class History
        COUNTS = %w[load operations_per_iteration concurrency].freeze
        LABELS = %w[fixture_revision workload_revision unit runtime runner_class instrumentation_revision clock isolation cache_state collection_mode].freeze
        ID = /\A[a-z][a-z0-9_]{0,63}\z/

        attr_reader :protocol_digest

        def initialize(series:, context:, metric:, iterations:, samples: 5)
          raise ArgumentError unless label?(series) && %w[wall_ns cpu_ns allocations reads].include?(metric)
          raise ArgumentError unless iterations.is_a?(Integer) && iterations.between?(1, 10_000)
          raise ArgumentError unless samples.is_a?(Integer) && samples.odd? && samples.between?(5, 101)

          validate_context(context)
          @metric, @iterations, @count = metric.dup.freeze, iterations, samples
          @protocol = immutable({"series" => series, "context" => context, "warmups" => 1, "iterations" => iterations,
            "samples" => samples, "metrics" => {metric => {"scope" => "process", "direction" => "lower", "statistic" => "p95"}}})
          @protocol_digest = Quality::Evidence.digest(@protocol).freeze
        end

        def record(id:, revision:, protocol_digest:, warmups_completed:, samples:)
          raise ArgumentError unless label?(id) && label?(revision) && protocol_digest == @protocol_digest && warmups_completed.eql?(1)
          raise ArgumentError unless samples.is_a?(Array) && samples.size == @count && samples.all? { |row| valid?(row) }

          ordered = samples.sort_by { |row| row.fetch("index") }
          raise ArgumentError unless ordered.each_index.all? { |i| ordered[i]["index"].eql?(i) }

          summary = summarize(ordered)
          input = {"protocol" => @protocol, "protocol_digest" => protocol_digest, "revision" => revision,
                   "samples" => ordered, "warmups_completed" => warmups_completed}
          immutable(input.merge("record_id" => id, "summary" => summary, "content_digest" => Quality::Evidence.digest(input)))
        end

        private

        def validate_context(context)
          raise ArgumentError unless context.is_a?(Hash) && context.keys.sort == (COUNTS + LABELS).sort
          raise ArgumentError unless COUNTS.all? { |key| context[key].is_a?(Integer) && context[key].positive? }
          raise ArgumentError unless LABELS.all? { |key| label?(context[key]) } && context["collection_mode"] == "independent"
        end

        def label?(value)
          value.is_a?(String) && ID.match?(value)
        end

        def summarize(ordered)
          stats = ordered.map { |row| row["metrics"][@metric].sort.fetch(((@iterations - 1) * 95 + 50) / 100) }
          median = stats.sort[@count / 2]
          {"median" => median, "min" => stats.min, "max" => stats.max, "statistics" => stats,
           "mad" => stats.map { |v| (v - median).abs }.sort[@count / 2]}
        end

        def immutable(value)
          raw = Quality::Evidence.encode(value)
          raise ArgumentError if raw.bytesize > Quality::Evidence::LIMIT

          JSON.parse(raw, freeze: true)
        end

        def valid?(row)
          return false unless row.is_a?(Hash) && row.keys.sort == %w[correct index metrics] && row["correct"].equal?(true)
          return false unless row["index"].is_a?(Integer) && row["metrics"].is_a?(Hash) && row["metrics"].keys == [@metric]

          values = row["metrics"][@metric]
          values.is_a?(Array) && values.size == @iterations && values.all? { |v| v.is_a?(Integer) && v.between?(0, 2**53 - 1) }
        end
      end
    end
  end
end
