# frozen_string_literal: true

require "spec_helper"
require "polyrun/benchmark/pressure"

RSpec.describe Polyrun::Benchmark::Pressure::Cooker do
  it "does not pass the gate with fewer than three samples" do
    observation = described_class.measure_samples(n: 2, label: "idle") {}

    expect(described_class.gate(observation, {"wall_s" => 1})).to include("pass" => false, "failures" => ["insufficient_samples"])
  end

  it "does not pass when a required series is unavailable" do
    expect(described_class.gate({"wall_s" => 0.1}, {"wall_s" => 1, "peak_rss_bytes" => 1}))
      .to include("pass" => false, "failures" => ["peak_rss_bytes"])
  end

  it "requires all observations for a gated or proposed series" do
    [nil, Float::INFINITY, Float::NAN, "0"].each do |bad|
      rows = [0, bad, 1].map { |v| {"metrics" => {"wall_s" => v, "cpu_s" => 1}} }
      result = described_class.aggregate(rows, label: "partial")
      expect(described_class.gate(result, {"wall_s" => 2})["pass"]).to be(false)
      expect(described_class.gate(result, {"cpu_s" => 1})["pass"]).to be(true)
      expect { described_class.propose_ceilings(result["series"], keys: ["wall_s"]) }.to raise_error(ArgumentError)
    end
  end

  it "refuses to propose from two samples or publish nonpositive headroom" do
    rows = Array.new(3) { {"metrics" => {"wall_s" => 1}} }
    expect { described_class.propose_ceilings(described_class.aggregate(rows.take(2), label: "small")) }.to raise_error(ArgumentError)
    expect { described_class.propose_ceilings(described_class.aggregate(rows, label: "full"), headroom: 0) }.to raise_error(ArgumentError)
  end
end
