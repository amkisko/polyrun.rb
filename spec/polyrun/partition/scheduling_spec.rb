require "spec_helper"
require_relative "../../../benchmarks/scheduling"

RSpec.describe Polyrun::Partition::Plan do
  def report_file(root, name, durations)
    path = File.join(root, name)
    examples = durations.map { |job, seconds| {file_path: job, status: "passed", run_time: seconds} }
    examples << {file_path: "a", status: "pending", run_time: 100}
    File.write(path, JSON.generate(summary: {failure_count: 0}, examples: examples))
    path
  end

  it "replays the training assignment before comparing it with the holdout" do
    Dir.mktmpdir do |root|
      training = report_file(root, "first", [["a", 2], ["a", 3], ["b", 2], ["c", 2], ["removed", 10]])
      holdout = report_file(root, "second", [["a", 1], ["b", 4], ["c", 4], ["new", 10]])
      result = Scheduling.replay(training, holdout)
      expect(result).to include(shared_files: 3, file_mae_us: 8_000_000.fdiv(3))
      expect(result.fetch(:workers).fetch(2))
        .to eq(predicted_peak_us: 5_000_000, replayed_peak_us: 8_000_000, hindsight_lpt_us: 5_000_000)
    end
  end

  it "keeps the exact finite quality bounds across all ordered five-job inputs" do
    report = Scheduling.report(ordered: true)
    limits = {
      "2/lpt" => [2765, 7, 6], "3/lpt" => [3125, 1, 1],
      "2/stable" => [1770, 13, 10], "3/stable" => [2843, 5, 4],
      "2/hrw" => [851, 12, 7], "3/hrw" => [149, 13, 5],
      "2/pinned" => [3104, 7, 6], "3/pinned" => [3125, 1, 1],
      "2/pin_cost" => [2440, 3, 2], "3/pin_cost" => [1503, 2, 1],
      "2/stale" => [586, 9, 5], "3/stale" => [463, 13, 5]
    }
    limits.each do |key, (optimal, numerator, denominator)|
      row = report.fetch(key)
      expect(row.fetch(:count)).to eq(3125)
      expect(row.fetch(:optimal)).to be >= optimal, "#{key} #{row.inspect}"
      expect(row.fetch(:worst)).to be <= Rational(numerator, denominator), "#{key} #{row.inspect}"
    end
    expect(report.fetch("2/stale").fetch(:peak_mae)).to be <= Rational(5047, 3125)
    expect(report.fetch("3/stale").fetch(:peak_mae)).to be <= Rational(5582, 3125)
  end

  it "charges hard constraints to the feasible optimum separately from the scheduling loss" do
    rows = Scheduling.cases([1, 1, 1, 3, 3], 3)
    constrained, best = rows.fetch(:pinned)
    expect(best).to eq(6)
    expect(constrained.fetch(:peak)).to eq(6)
    expect(rows.fetch(:pin_cost).last).to eq(3)
  end
end
