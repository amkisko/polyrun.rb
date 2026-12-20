require "spec_helper"
require "polyrun/property"

RSpec.describe Polyrun::Property do
  let(:generators) { described_class }

  def stream(index = 0, **limits)
    described_class::Draw.new("42", "stack_size", index, **limits)
  end

  it "reproduces the published case and skips rejected random words" do
    draw = stream
    expect(Array.new(4) { draw.pick(11) }).to eq([6, 2, 0, 8])
    draw = stream
    allow(draw).to receive(:word).and_return(2**64 - 1, 7)
    expect(draw.pick(10)).to eq(7)
    expect(draw.words).to eq(2)
  end

  it "has independent case streams even with different worker completion orders" do
    input = generators.array(of: generators.integer(min: -10, max: 10), min: 1, max: 6)
    ordered = 100.times.map { |i| input.draw(stream(i)) }
    parallel = 4.times.map do |worker|
      Thread.new { (worker...100).step(4).to_h { |i| [i, input.draw(stream(i))] } }
    end
    expect(parallel.reverse.flat_map { |thread| thread.value.to_a }.sort.map(&:last)).to eq(ordered)
    expect(ordered.uniq.size).to be > 50
  end

  it "consumes words for singleton choices and bounds both words and structure" do
    draw = stream(max_words: 1)
    expect(generators.integer(min: 4, max: 4).draw(draw)).to eq(4)
    expect { draw.pick(1) }.to raise_error(described_class::Limit, "max_words")
    input = generators.array(of: generators.constant(nil), min: 2, max: 2)
    expect { input.draw(stream(max_nodes: 2)) }.to raise_error(described_class::Limit, "max_nodes")
    expect { input.draw(stream(max_value_bytes: 10)) }.to raise_error(described_class::Limit, "max_value_bytes")
    expect(input.draw(stream(max_value_bytes: 11))).to eq([nil, nil])
  end

  it "preserves Unicode scalars, descriptor order and independent mutable values" do
    text = generators.text(alphabet: "😀ä", min: 3, max: 3)
    input = generators.record("z" => generators.constant({"list" => ["a"]}), "a" => text)
    first = input.draw(stream)
    expect(first.keys).to eq(%w[a z])
    expect(first["a"].length).to eq(3)
    first["z"]["list"].first.clear
    expect(input.draw(stream)["z"]).to eq("list" => ["a"])
  end

  it "rejects cycles, unsafe values and impossible or ambiguous examples" do
    cyclic = []
    cyclic << cyclic
    [cyclic, 2**53, Float::NAN, {"a" => Object.new}].each do |bad|
      expect { generators.constant(bad) }.to raise_error(ArgumentError)
    end
    expect { generators.integer(min: 5, max: 4) }.to raise_error(ArgumentError)
    expect { generators.elements([]) }.to raise_error(ArgumentError)
    expect { generators.text(alphabet: "aa", min: 0, max: 1) }.to raise_error(ArgumentError)
    both = generators.one_of(generators.constant(true), generators.boolean)
    expect { generators.check(:ambiguous, input: both, examples: [true]) {} }.to raise_error(ArgumentError)
  end
end
