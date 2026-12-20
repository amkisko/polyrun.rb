require "spec_helper"

RSpec.describe Polyrun::Timing::Stats do
  def summarize(samples)
    {runs: samples.size, mean: samples.sum.fdiv(samples.size), min: samples.min, max: samples.max,
     last_seconds: samples.last, p95: samples.sort.fetch((95 * samples.size - 1) / 100)}
  end

  describe ".merge_entries" do
    it "rejects fractional, negative and malformed counts before weighting" do
      [[:runs, 0.5], [:runs, -1], [:failures, "bad"], [:timeouts, -1]].each do |field, value|
        expect { described_class.merge_entries({field => value}, 2) }.to raise_error(Polyrun::Error, /#{field}/)
      end
    end

    it "keeps fragment maxima when identical summaries admit different pooled nearest-rank p95s" do
      groups = [[3, 3], [2, 4]].map { |pair| [1] * 16 + pair + [7, 9] }
      other = [1] * 20
      expect(groups.map { |group| summarize(group) }.uniq.size).to eq(1)
      expect(groups.map { |group| summarize(group + other).fetch(:p95) }).to eq([3, 4])
      groups.each do |group|
        merged = described_class.merge_entries(summarize(group), summarize(other))
        expect(merged).to include("p95" => 7, "last_seconds" => 9, "runs" => 40, "mean" => 1.45)
        expect(Polyrun::Timing::VarianceReport.analyze("a" => merged).map { |flag| flag.fetch(:kind) })
          .to contain_exactly("high_variance", "runtime_regression")
      end
    end

    it "excludes empty fragments from durations and weights while preserving event totals" do
      measured = {"runs" => 3, "mean" => 2, "min" => 1, "max" => 3, "last_seconds" => 2, "p95" => 3}
      empty = {"runs" => 0, "last_seconds" => 80, "min" => 0, "timeouts" => 1}
      [empty, measured].permutation do |left, right|
        merged = described_class.merge_entries(left, right)
        expect(merged).to include(measured.merge("timeouts" => 1))
        expect(described_class.binpack_weight(merged)).to eq(2)
        expect(Polyrun::Timing::VarianceReport.analyze("a" => merged)).to be_empty
      end
      expect(described_class.binpack_weight(empty)).to eq(0)
    end

    it "keeps a finite weighted mean when the intermediate sum overflows" do
      [{mean: Float::MAX, runs: 2}, Float::MAX / 2].permutation do |left, right|
        merged = described_class.merge_entries(left, right)
        expect(merged.fetch("mean")).to eq((Float::MAX.to_r * 5 / 6).to_f)
        expect(JSON.parse(JSON.generate(merged))).to eq(merged)
      end
    end

    it "preserves total runs, event counts and the run-weighted mean under regrouping" do
      samples = [[1], [1, 3], [3, 5, 7]]
      expected = Rational(samples.flatten.sum, samples.flatten.size)
      entries = samples.map do |times|
        {"runs" => times.size, "mean" => times.sum.fdiv(times.size), "min" => times.min,
         "max" => times.max, "failures" => times.count(1), "timeouts" => times.count(5)}
      end
      entries.permutation do |a, b, c|
        combined = expect_success { described_class.merge_entries(a, described_class.merge_entries(b, c)) }
        expect(combined.values_at("runs", "failures", "timeouts", "min", "max")).to eq([6, 2, 1, 1, 7])
        expect(combined.fetch("mean")).to be_within(1e-12).of(expected.to_f)
      end
    end

    it "defaults mean to 0.0 when both sides have zero runs" do
      merged = described_class.merge_entries({"runs" => 0, "mean" => 5.0}, {"runs" => 0, "mean" => 3.0})
      expect(merged["runs"]).to eq(0)
      expect(merged["mean"]).to eq(0.0)
      expect(merged["mean"]).not_to be_nan
    end
  end
end
