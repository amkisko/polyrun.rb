# frozen_string_literal: true

require "spec_helper"
require_relative "../../../benchmarks/cooker"

RSpec.describe Polyrun::Bench::CookerRun do
  it "writes and merges the deterministic disk fixture and measures its bytes" do
    sizes = []
    merged = described_class.disk_once(2, 4, 3) { |bytes| sizes << bytes }

    expect(sizes.size).to eq(3)
    expect(sizes).to all(be_positive)
    expect(merged.keys).to contain_exactly("/m/0.rb", "/m/1.rb")
    expect(merged.values.map { |entry| entry.fetch("lines").length }).to eq([4, 4])
  end
end
