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
end
