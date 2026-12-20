require "spec_helper"

RSpec.describe Polyrun::Partition::MinHeap do
  it "adds a job to the lightest shard and preserves the index tie-break" do
    heap = described_class.new
    heap.push(1, 0)
    heap.push(0, 1)
    heap.push(2, 2)
    expect([heap.add_to_min(1), heap.add_to_min(3), heap.add_to_min(2)]).to eq([1, 0, 1])
    expect(heap.pop_min).to eq([2.0, 2])
  end

  it "pops increasing load with tie-break on shard index" do
    h = described_class.new
    h.push(0.0, 2)
    h.push(0.0, 0)
    h.push(0.0, 1)
    load, j = h.pop_min
    expect([load, j]).to eq([0.0, 0])
  end
end
