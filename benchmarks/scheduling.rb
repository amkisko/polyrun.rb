# frozen_string_literal: true

require "json"
require "polyrun/error"
require "polyrun/partition/plan"

module Scheduling
  JOBS = %w[a b c d e].freeze
  WEIGHTS = (1..5).to_a.freeze
  PINS = {"d" => 0, "e" => 0}.freeze

  module_function

  def optimum(actual, workers, pins = {})
    choices = (0...workers).to_a
    free = actual.keys - pins.keys
    initial = Array.new(workers, 0)
    pins.each { |job, worker| initial[worker] += actual.fetch(job) }
    choices.repeated_permutation(free.length).map do |assignment|
      loads = initial.dup
      free.each_with_index { |job, index| loads[assignment[index]] += actual.fetch(job) }
      loads.max
    end.min
  end

  def assess(actual, workers, predicted, strategy: "cost_binpack", pins: {}, saved: nil)
    plan = Polyrun::Partition::Plan.new(items: actual.keys, costs: predicted, total_shards: workers,
      strategy: strategy, seed: 42, constraints: {pin: pins}, stable_assignment: saved)
    groups = Array.new(workers) { |index| plan.shard(index) }
    raise "lost or duplicated job" unless groups.flatten.sort == actual.keys.sort
    raise "ignored pin" unless pins.all? { |job, worker| groups.fetch(worker).include?(job) }

    predicted_loads = groups.map { |group| group.sum { |job| predicted.fetch(job) } }
    raise "incorrect predicted loads" unless plan.shard_weight_totals == predicted_loads

    loads = groups.map { |group| group.sum { |job| actual.fetch(job) } }
    {peak: loads.max, predicted_peak: predicted_loads.max, groups: groups}
  end

  def cases(weights, workers)
    actual = JOBS.zip(weights).to_h
    saved = JOBS.each_with_index.to_h { |job, i| [job, i % workers] }
    stale = JOBS.zip(weights.rotate(2)).to_h
    best = optimum(actual, workers)
    constrained = optimum(actual, workers, PINS)
    raise "invalid optimum" unless best >= weights.max && best * workers >= weights.sum && constrained >= best

    {
      lpt: [assess(actual, workers, actual), best],
      stable: [assess(actual, workers, actual, strategy: "stable_cost_binpack", saved: saved), best],
      hrw: [assess(actual, workers, actual, strategy: "hrw"), best],
      pinned: [assess(actual, workers, actual, pins: PINS), constrained],
      pin_cost: [{peak: constrained, predicted_peak: constrained}, best],
      stale: [assess(actual, workers, stale), best]
    }
  end

  def report(ordered: false)
    results = {}
    [2, 3].each do |workers|
      vectors = ordered ? WEIGHTS.repeated_permutation(5) : WEIGHTS.repeated_combination(5)
      vectors.each do |weights|
        cases(weights, workers).each do |name, (result, best)|
          key = "#{workers}/#{name}"
          row = results[key] ||= {count: 0, optimal: 0, worst: 0, total_error: 0}
          ratio = Rational(result.fetch(:peak), best)
          raise "below optimum: #{key} #{weights}" if ratio < 1

          row[:count] += 1
          row[:optimal] += 1 if ratio == 1
          row[:total_error] += (result.fetch(:predicted_peak) - result.fetch(:peak)).abs
          next if ratio <= row[:worst]

          row[:worst] = ratio
          row[:witness] = result.merge(weights: weights, optimum: best)
        end
      end
    end
    results.each_value { |row| row[:peak_mae] = Rational(row.delete(:total_error), row.fetch(:count)) }
    results
  end

  def file_times(path)
    report = JSON.parse(File.read(path))
    summary = report.fetch("summary")
    raise "failed run" unless summary.fetch("failure_count").zero?
    raise "incomplete run" unless summary.fetch("errors_outside_of_examples_count", 0).zero?
    examples = report.fetch("examples")
    raise "incomplete run" unless summary.fetch("example_count", examples.size) == examples.size

    totals = Hash.new(0)
    examples.each do |example|
      next unless example.fetch("status") == "passed"

      duration = example.fetch("run_time")
      raise "invalid duration" unless duration.is_a?(Numeric) && duration.finite? && duration >= 0

      totals[example.fetch("file_path")] += (duration * 1_000_000).round
    end
    totals
  end

  def replay(training, holdout)
    predicted = file_times(training)
    measured = file_times(holdout)
    common = (predicted.keys & measured.keys).sort
    raise "no shared observations" if common.empty?

    actual = measured.slice(*common)
    error = common.sum { |path| (predicted.fetch(path) - actual.fetch(path)).abs }
    results = [2, 3, 5].to_h do |workers|
      replayed = assess(actual, workers, predicted.slice(*common))
      hindsight = assess(actual, workers, actual)
      [workers, {predicted_peak_us: replayed.fetch(:predicted_peak), replayed_peak_us: replayed.fetch(:peak),
                 hindsight_lpt_us: hindsight.fetch(:peak)}]
    end
    {training_files: predicted.size, holdout_files: measured.size, shared_files: common.size,
     file_mae_us: error.fdiv(common.size), workers: results}
  end
end

if $PROGRAM_NAME == __FILE__
  if ARGV.length == 3 && ARGV.first == "--replay"
    puts JSON.pretty_generate(Scheduling.replay(*ARGV.drop(1)))
  else
    abort "usage: scheduling.rb [--ordered | --replay TRAIN.json HOLDOUT.json]" unless [[], ["--ordered"]].include?(ARGV)
    puts JSON.pretty_generate(Scheduling.report(ordered: ARGV.any?))
  end
end
