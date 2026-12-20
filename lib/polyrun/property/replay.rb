# frozen_string_literal: true

require_relative "../quality/evidence"
require_relative "failure_report"

module Polyrun
  module Property
    class Replay
      Evidence = Quality::Evidence
      REVISIONS = %w[workload fixture assertion].freeze

      attr_writer :choices
      attr_reader :context, :definition_digest, :value, :record, :variant

      def self.prepare!(settings)
        revisions = settings["revisions"]
        strict = revisions&.keys&.sort == REVISIONS.sort
        raise ArgumentError if !strict && (settings["retain_cases"] || settings["report"] || settings["case"])
        return unless strict

        private_directory!(settings) if settings["retain_cases"]
        settings["fixture_digests"] = settings.fetch("public_fixtures").map { |file| Digest::SHA256.hexdigest(Evidence.read(file)) }
        load_evidence!(settings)
      end

      def self.load_evidence!(settings)
        if settings["case"]
          load_case!(settings)
        elsif settings["report"]
          settings["record"] = FailureReport.select(Evidence.parse(Evidence.read(settings["report"])), settings["id"])
        else
          return
        end
        settings.merge!(settings["record"].slice("id", "kind", "index", "seed"))
      end

      def self.private_directory!(settings)
        directory = Evidence.path(settings.fetch("case_dir"))
        raise ArgumentError unless File.directory?(directory)

        Evidence.private!(File.stat(directory))
        directory
      end

      def self.load_case!(settings)
        raise ArgumentError unless settings["retain_cases"] && File.dirname(settings["case"]) == settings["case_dir"]

        data = Evidence.parse(Evidence.read(settings["case"], private_file: true))
        raise ArgumentError unless data.is_a?(Hash) && data.keys.sort == %w[choices digest replay schema value variant]
        raise ArgumentError unless data["schema"] == "polyrun.case/1" && data["choices"].is_a?(Array) && %w[original reduced].include?(data["variant"])
        raise ArgumentError unless data["digest"] == Evidence.digest(data.except("digest"))

        FailureReport.validate!(data["replay"])
        settings["retained"] = data
        settings["record"] = data.fetch("replay")
      end

      def initialize(definition, settings)
        @settings = settings
        @record = settings["record"]
        @context = settings.slice("max_words", "max_nodes", "max_value_bytes", "fixture_digests").merge(settings.fetch("revisions"),
          "runtime" => [RUBY_ENGINE, RUBY_VERSION], "tool" => "property_1",
          "locale" => Encoding.default_external.name, "time_zone" => Time.now.utc_offset)
        @definition_digest = Evidence.digest([definition.id, definition.input.descriptor, definition.examples, context["assertion"], "draw.1"])
        verify_context!(settings) if record
      end

      def verify_context!(settings)
        previous = record["context"]
        raise ArgumentError unless record["definition_digest"] == definition_digest && previous.is_a?(Hash) &&
          record["context_digest"] == Evidence.digest(previous) && Property.valid_label?(previous["workload"])
        expected = (settings["mode"] == "regression") ? context.merge("workload" => previous["workload"]) : context
        raise ArgumentError unless previous == expected
      end

      def validate!(definition, generated, words, limits)
        raise ArgumentError unless words == record["words"]

        retained = @settings["retained"]
        @variant = retained ? retained["variant"] : "original"
        @value = retained ? retained.fetch("value") : generated
        if variant == "original"
          raise ArgumentError unless value.eql?(generated)
          raise ArgumentError if retained && retained["choices"] != @choices
        else
          raise ArgumentError unless retained["choices"].empty? && definition.input.accepts?(value)
        end

        Draw.new("0", "validation", 0, **limits).copy(value)
      end

      def retain(replay, value, variant)
        document = {"schema" => "polyrun.case/1", "replay" => replay, "variant" => variant, "value" => value, "choices" => (variant == "original") ? @choices : []}
        document["digest"] = Evidence.digest(document)
        directory = self.class.private_directory!(@settings)
        file = File.join(directory, "#{replay.fetch("id")}-#{document["digest"]}.polyrun-case.json")
        Evidence.publish(file, Evidence.encode(document))
      end
    end
  end
end
