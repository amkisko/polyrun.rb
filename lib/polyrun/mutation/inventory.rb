# frozen_string_literal: true

require "securerandom"
require_relative "../quality/evidence"

module Polyrun
  module Mutation
    # In-process qualification of a fixed plan. Fragments contain no child streams.
    class Inventory
      FIELDS = %w[code exitstatus executed_tests assertion_failures errors selection].freeze

      def initialize(total, plan, &execute)
        raise ArgumentError unless total.is_a?(Integer) && total.between?(1, 10_000)

        @run_id = SecureRandom.hex(16)
        @total = total
        @plan, @execute = plan, execute
        @assignments = distribution.map { |_, edits| keys(edits) }
        @digest = Quality::Evidence.digest(@assignments)
      end

      def run(shard)
        raise ArgumentError unless shard.is_a?(Integer) && shard.between?(1, @total)
        current = distribution
        raise ArgumentError, "changed inventory" unless current.map { |_, edits| keys(edits) } == @assignments

        report = @execute.call(*current.fetch(shard - 1))
        {"run_id" => @run_id, "inventory_digest" => @digest, "shard" => shard,
         "baseline" => report["baseline"]&.slice(*FIELDS), "results" => report["results"].map { |r| r.slice("id", *FIELDS) }}
      end

      def merge(fragments)
        outcomes = {}
        shards = {}
        incomplete = false
        fragments.each do |fragment|
          shard = validate_fragment!(fragment)
          raise ArgumentError if shards.key?(shard) && shards[shard] != fragment
          next if shards.key?(shard)

          shards[shard] = fragment
          complete = collect(fragment, @assignments.fetch(shard - 1), outcomes)
          incomplete ||= !complete
        end
        raise ArgumentError if shards.values.filter_map { |row| row.dig("baseline", "selection") }.uniq.size > 1

        missing = (1..@total).to_a - shards.keys
        return {"status" => "INCOMPLETE", "missing_shards" => missing} if incomplete || missing.any?

        {"status" => "PASS", "outcomes" => outcomes, "inventory_digest" => @digest, "run_id" => @run_id,
         "killed" => outcomes.values.count("KILLED"), "survived" => outcomes.values.count("SURVIVED")}
      rescue ArgumentError, KeyError, TypeError, NoMethodError
        {"status" => "INVALID"}
      end

      def compare(before, after)
        ids = @assignments.flatten(1).map(&:first).sort
        validate_comparison!(ids, before, after)
        raise ArgumentError unless after["run_id"] == @run_id && before["run_id"] != @run_id

        changed = ids.select { |id| before["outcomes"][id] != after["outcomes"][id] }
        lost, gained = changed.partition { |id| before["outcomes"][id] == "KILLED" }
        {"status" => lost.empty? ? "PASS" : "FAIL", "killed_to_survived" => lost, "survived_to_killed" => gained}
      end

      private

      def validate_comparison!(ids, before, after)
        [before, after].each do |report|
          raise ArgumentError unless report["status"] == "PASS" && report["inventory_digest"] == @digest &&
            report["outcomes"].keys.sort == ids && (report["outcomes"].values - %w[KILLED SURVIVED]).empty?
        end
      end

      def validate_fragment!(fragment)
        raise ArgumentError unless fragment.is_a?(Hash) && fragment.keys.sort == %w[baseline inventory_digest results run_id shard]
        shard = fragment.fetch("shard")
        raise ArgumentError unless shard.is_a?(Integer) && shard.between?(1, @total)
        raise ArgumentError unless fragment.values_at("run_id", "inventory_digest") == [@run_id, @digest]
        raise ArgumentError unless fragment["results"].is_a?(Array)
        raise ArgumentError if fragment["baseline"] && (fragment["baseline"].keys - FIELDS).any?
        raise ArgumentError if fragment["results"].any? { |r| (r.keys - FIELDS - ["id"]).any? }

        shard
      end

      def distribution
        subjects, rows = @plan.call
        groups = rows.group_by { |row| row["subject"] }
        raise ArgumentError if rows.empty? || groups.keys.sort != subjects

        shards = Array.new(@total) { [[], []] }
        subjects.each_with_index do |subject, i|
          names, mutations = shards[i % @total]
          names << subject
          mutations.concat(groups.fetch(subject))
        end
        shards
      end

      def keys(rows)
        rows.map { |row| row.values_at("id", "original_hash", "source_hash") }.sort
      end

      def collect(fragment, planned, outcomes)
        rows = fragment.fetch("results")
        ids = rows.map { |row| row.fetch("id") }
        expected = planned.map(&:first)
        raise ArgumentError if ids.uniq != ids || (ids - expected).any?
        return false unless ids.sort == expected

        base = fragment["baseline"]
        return base.nil? if ids.empty?
        return false unless base && base["code"] == "BASELINE_OK" && base["exitstatus"] == 0 && RSpecEvidence.valid?(base, nil, 0)

        complete_rows?(rows, base, outcomes)
      end

      def complete_rows?(rows, base, outcomes)
        rows.all? do |row|
          status = {"KILLED" => 1, "SURVIVED" => 0}[row["code"]]
          outcomes[row["id"]] = row["code"]
          status && row["exitstatus"] == status && RSpecEvidence.valid?(row, base["selection"], status) &&
            row["executed_tests"] == base["executed_tests"]
        end
      end
    end
  end
end
