# frozen_string_literal: true

require_relative "../property"
require_relative "check"
require_relative "shrink"
require_relative "replay"
require_relative "scenario"

module Polyrun
  module Property
    class Runner
      include Scenario

      def initialize(definition, options)
        @definition = definition
        @options = options
        @evidence = Replay.new(definition, options) if options["revisions"]
        @replay = options["operation"] == "property.replay"
        @limits = options.slice("max_words", "max_nodes", "max_value_bytes").transform_keys(&:to_sym)
        planned = @replay ? 1 : definition.examples.size + options.fetch("cases")
        @counts = {"planned" => planned, "executed" => 0, "passed" => 0, "failed" => 0,
                   "discarded" => 0, "unrun" => planned, "confirmations" => 0}
        @data = {"id" => definition.id, "seed" => options.fetch("seed"), "algorithm" => "draw.1",
                 "verification" => @evidence ? "declared" : "undeclared_revision"}
      end

      def call
        return replay if @replay

        @definition.examples.each_index do |i|
          verdict = attempt("example", i)
          return verdict if verdict
        end
        index = 0
        while @counts["unrun"].positive?
          verdict = attempt("generated", index)
          return verdict if verdict

          index += 1
        end
        result("PASS", "ok")
      rescue Limit => error
        @data["limit"] = @options.fetch(error.message)
        result("INCOMPLETE", error.message)
      end

      private

      def replay
        index = @options.fetch("index")
        kind = @options.fetch("kind")
        return result("INVALID", "unknown_example") if kind == "example" && index >= @definition.examples.size

        attempt(kind, index) || result("PASS", "ok")
      end

      def attempt(kind, index)
        return scenario(index) unless @definition.input.is_a?(Generator)

        draw = Draw.new(@data["seed"], @definition.id, index, **@limits)
        value = (kind == "example") ? draw.copy(@definition.examples.fetch(index)) : @definition.input.draw(draw)
        @evidence.choices = draw.choices if @evidence
        return verify(value, draw.words) if @evidence&.record

        outcome = Check.new.evaluate(@definition.callback, value)
        case outcome
        when :pass then accept("passed")
        when :discard then discard(kind)
        when String then confirm(value, outcome, kind, index, draw.words)
        else result("INCOMPLETE", outcome.to_s)
        end
      end

      def verify(value, words)
        @evidence.validate!(@definition, value, words, @limits)
        expected = @evidence.record.fetch("failure")
        @data.merge!("mode" => @options["mode"], "variant" => @evidence.variant,
          "previous_context" => @evidence.record["context"], "context" => @evidence.context)
        first, second = Array.new(2) { Check.new.evaluate(@definition.callback, @evidence.value) }
        @counts["confirmations"] += 1
        return result("INCOMPLETE", "diverged") unless first == second

        verified_result(first, expected)
      end

      def verified_result(first, expected)
        regression = @options["mode"] == "regression"
        if first == :pass
          accept("passed")
          return regression ? result("PASS", "fixed") : result("INCOMPLETE", "not_reproduced")
        end
        return result("INCOMPLETE", "discarded") if first == :discard
        return result("INCOMPLETE", "diverged") unless first.is_a?(String)

        @data["observed"] = expected.merge("label" => first)
        matches = first == expected["label"]
        return result("INCOMPLETE", "diverged") unless regression || matches

        accept("failed")
        result("FAIL", matches ? "reproduced" : "different_failure")
      end

      def discard(kind)
        @counts["discarded"] += 1
        return result("INCOMPLETE", "discarded") if @replay || kind == "example"
        return if @counts["discarded"] <= @options["max_discards"]

        @data["limit"] = @options["max_discards"]
        result("INCOMPLETE", "discard_limit")
      end

      def confirm(value, label, kind, index, words)
        @counts["confirmations"] += 1
        return result("INCOMPLETE", "unstable") unless Check.new.evaluate(@definition.callback, value) == label

        accept("failed")
        identity = {"id" => @definition.id, "label" => label, "kind" => "assertion"}
        @data["replay"] = @data.merge("kind" => kind, "index" => index, "words" => words, "failure" => identity)
        if @evidence
          @data["replay"].merge!("definition_digest" => @evidence.definition_digest, "context" => @evidence.context,
            "context_digest" => Quality::Evidence.digest(@evidence.context))
        end
        finish_failure(value, label)
      end

      def finish_failure(value, label)
        if !@replay && @options.dig("shrink", "enabled")
          shrink = Shrink.new(@definition, label, @options.fetch("shrink"), @limits)
          @data["shrink"] = shrink.call(value)
          return result("INCOMPLETE", "shrink_error") if @data["shrink"]["status"] == "error"
        end
        if !@replay && @options["retain_cases"]
          @evidence.retain(@data["replay"], value, "original")
          @evidence.retain(@data["replay"], shrink.best, "reduced") if shrink && shrink.best != value
        end
        result("FAIL", "violation")
      rescue IOError, SystemCallError
        result("INCOMPLETE", "retention_failed")
      end

      def accept(key)
        @counts["executed"] += 1
        @counts[key] += 1
        @counts["unrun"] -= 1
        nil
      end

      def result(status, reason)
        @data.merge("status" => status, "reason" => reason, "counts" => @counts)
      end
    end
  end
end
