# frozen_string_literal: true

require "set"
require "timeout"

module Polyrun
  module Property
    class Shrink
      attr_reader :best

      def initialize(definition, label, options, limits)
        @generator = definition.input
        @callback = definition.callback
        @label = label
        @options = options
        @limits = limits
        @metrics = {"proposals" => 0, "executions" => 0, "accepted" => 0, "discarded" => 0, "duplicates" => 0}
      end

      def call(original)
        start = clock
        @deadline = start + @options.fetch("timeout_ms")
        @best = original
        @metrics["original_rank"] = @metrics["best_rank"] = @generator.rank(original)
        status = Timeout.timeout(@options.fetch("timeout_ms") / 1000.0) { search }
        summary(status, start)
      rescue Timeout::Error
        summary("budget", start, "timeout_ms")
      rescue Limit => error
        summary("budget", start, error.message)
      end

      private

      def search
        catch(:reduction_stopped) do
          throw :reduction_stopped, "partial" unless @metrics["best_rank"]

          loop do
            break "local_minimum" unless improve
          end
        end
      end

      def summary(status, start, reason = status)
        %w[original_rank best_rank].each do |key|
          @metrics[key] = @metrics[key]&.map { |part| (part > Draw::SAFE) ? part.to_s : part }
        end
        if status == "budget"
          @metrics["limit"] = @options.fetch(reason) { @limits.fetch(reason.to_sym) }
        end
        @metrics.merge("status" => status, "reason" => reason, "elapsed_ms" => clock - start)
      end

      def improve
        seen = Set.new
        @generator.reductions(@best) do |candidate|
          raise Limit, "max_attempts" if @metrics["proposals"] >= @options.fetch("max_attempts")
          @metrics["proposals"] += 1
          unless seen.add?(candidate)
            @metrics["duplicates"] += 1
            next
          end
          next unless confirmed?(candidate)

          @best = candidate
          @metrics["accepted"] += 1
          @metrics["best_rank"] = @generator.rank(candidate)
          return true
        end
        false
      end

      def confirmed?(candidate)
        Draw.new("0", "validation", 0, **@limits).copy(candidate)
        result = evaluate(candidate)
        if result == :pass || result == :discard || (result.is_a?(String) && result != @label)
          @metrics["discarded"] += 1
          return false
        end
        throw :reduction_stopped, "error" unless result == @label
        throw :reduction_stopped, "unstable" unless evaluate(candidate) == @label

        true
      end

      def evaluate(candidate)
        raise Limit, "timeout_ms" if clock >= @deadline

        @metrics["executions"] += 1
        Check.new.evaluate(@callback, candidate)
      end

      def clock
        Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
      end
    end
  end
end
