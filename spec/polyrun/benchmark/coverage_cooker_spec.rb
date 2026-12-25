# frozen_string_literal: true

require "spec_helper"
require_relative "../../../benchmarks/cooker"

RSpec.describe Polyrun::Bench::CookerRun do
  it "writes and merges the deterministic disk fixture and measures its bytes" do
    sizes = []
    merged = described_class.disk_once(2, 4, 3) { |bytes| sizes << bytes }

    measurement = described_class.measure_load!(2, 4, 3, 3, label: "verify")
    expect(measurement["digests"]).to eq([Digest::SHA256.hexdigest(JSON.generate(merged))] * 3)
    expect(sizes.size).to eq(3)
    expect(sizes).to all(be_positive)
    expect(merged.keys).to contain_exactly("/m/0.rb", "/m/1.rb")
    expect(merged.values.map { |entry| entry.fetch("lines").length }).to eq([4, 4])
  end

  it "refuses to gate a smaller workload against stress ceilings" do
    expect { described_class.gate!(40, 80, 6, 3) }.to raise_error(ArgumentError, /load/)
  end

  it "stores verified workload dimensions and preserves the old limits after an under-sampled write" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "limits.json")
      stub_const("Polyrun::Bench::CookerRun::CEILINGS", path)
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with("CEILINGS_JSON").and_return('{"storage_delta_bytes":999999}')
      expect(described_class.write_ceilings_from_env!(2, 4, 3, 3)["pass"]).to be(true)
      saved = File.read(path)
      expect(described_class.gate!(2, 4, 3, 3)["pass"]).to be(true)
      expect(described_class.write_ceilings_from_env!(3, 4, 3, 1)["pass"]).to be(false)
      expect(File.read(path)).to eq(saved)
      stale = JSON.parse(saved)
      stale["meta"]["digest"] = "0" * 64
      File.write(path, JSON.generate(stale))
      expect(described_class.gate!(2, 4, 3, 3)["failures"]).to include("digest")
      expect { described_class.gate!(3, 4, 3, 3) }.to raise_error(ArgumentError)
    end
  end
end
