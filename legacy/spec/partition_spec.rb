require "tmpdir"
require_relative "../lib/polyrun/legacy"

RSpec.describe Polyrun::Legacy::Partition do
  it "sorts the paths and assigns each to a shard in round-robin order" do
    expect(described_class.round_robin(%w[d b c a], 3)).to eq([%w[a d], %w[b], %w[c]])
  end

  it "omits empty partitions when paths are present" do
    expect(described_class.round_robin(%w[b a], 5)).to eq([%w[a], %w[b]])
  end

  it "allocates every shard for a command that selects its own paths" do
    expect(described_class.round_robin([], 3)).to eq([[], [], []])
  end

  it "rejects a worker count below one" do
    expect { described_class.round_robin(%w[a], 0) }.to raise_error(ArgumentError, /positive/)
  end

  it "keeps the original timing weights when the caller changes directory before reading the plan" do
    Dir.mktmpdir do |directory|
      plan = Dir.chdir(directory) do # rubocop:disable ThreadSafety/DirChdir -- exercise the caller's directory change in this serial example
        File.write("weights", '{"a":10,"b":2}')
        described_class::Plan.new(%w[a b], 2, timing: "weights")
      end
      expect(plan.manifest(0)["shard_seconds"]).to eq([10.0, 2.0])
    end
  end
end
