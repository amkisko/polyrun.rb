require "spec_helper"

RSpec.describe Polyrun::Partition::Plan do
  def partition(items, count, **options)
    plan = described_class.new(items: items, total_shards: count, **options)
    Array.new(count) { |index| plan.shard(index) }
  end

  def scan_loads(items, count, costs)
    buckets = Array.new(count) { [] }
    items.sort_by { |path| [-costs.fetch(path), path] }.each do |item|
      bucket = buckets.min_by { |paths| paths.sum { |path| costs.fetch(path) } }
      bucket << item
    end
    buckets
  end

  it "matches a direct greedy scan for short lists with ties, zero cost and repeated paths" do
    names = %w[a b c]
    [0, 1, 2].repeated_permutation(3) do |weights|
      costs = names.zip(weights).to_h
      (0..4).each do |length|
        names.repeated_permutation(length) do |items|
          (1..3).each do |count|
            actual = partition(items, count, strategy: "cost_binpack", costs: costs)
            expect(actual).to eq(scan_loads(items, count, costs)), "items=#{items} costs=#{costs} shards=#{count}"
          end
        end
      end
    end
  end

  it "preserves every occurrence after normalizing example locators, including empty shards" do
    root = File.realpath(Dir.pwd)
    names = %w[a.rb:2 b.rb:1 ./a.rb:2]
    expected = ["#{root}/a.rb:2", "#{root}/b.rb:1", "#{root}/a.rb:2"]
    %w[round_robin preserve_order_round_robin random_round_robin lazy_robin cost_binpack
      stable_cost_binpack hrw weighted_hrw].each do |strategy|
      plan = described_class.new(items: names, total_shards: 5, seed: 7, strategy: strategy,
        timing_granularity: :example, costs: {"a.rb:2" => 3, "b.rb:1" => 5})
      paths = 5.times.flat_map { |index| plan.manifest(index).fetch("paths") }
      expect(paths.tally).to eq(expected.tally), strategy
      expect(plan.shard_weight_totals.sum).to eq(11) unless plan.shard_weight_totals.empty?
    end
  end

  it "uses a saved placement at the threshold and rebalances just beyond it" do
    options = {strategy: "stable_cost_binpack", costs: {"a" => 2, "b" => 1, "c" => 1},
               stable_assignment: {"a" => 1, "b" => 1, "c" => 0}}
    expect(partition(%w[a b c], 2, **options, stable_imbalance_threshold: 1.5)).to eq([["c"], %w[a b]])
    expect(partition(%w[a b c], 2, **options, stable_imbalance_threshold: 1.5.prev_float)).to eq([["a"], %w[b c]])
  end

  it "applies the first matching pin before serial or saved placement" do
    %w[hrw weighted_hrw cost_binpack stable_cost_binpack].each do |strategy|
      result = partition(%w[./spec/a.rb spec/b.rb], 2, strategy: strategy,
        constraints: {pin: {"spec/a*" => 1, "spec/a.rb" => 0}, serial_glob: ["**/*.rb"]},
        costs: {"spec/a.rb" => 1}, stable_assignment: {"spec/a.rb" => 0})
      expect(result).to eq([["spec/b.rb"], ["./spec/a.rb"]]), strategy
    end
  end

  it "recognizes a dot-relative pin for a clean relative path" do
    result = partition(["spec/a.rb"], 2, strategy: "cost_binpack",
      constraints: {pin: {"./spec/a.rb" => 1}}, costs: {"spec/a.rb" => 1})
    expect(result).to eq([[], ["spec/a.rb"]])
  end

  it "moves paths only to a newly added shard and only away from a higher penalty" do
    paths = Array.new(96) { |index| "item-#{index}" }
    %w[hrw weighted_hrw].each do |strategy|
      options = {strategy: strategy, shard_weights: [1, 2, 1], seed: 42}
      old = partition(paths, 3, **options)
      expanded = partition(paths, 4, **options)
      old.each_index { |index| expect(expanded[index] - old[index]).to be_empty }
      next unless strategy == "weighted_hrw"

      penalized = partition(paths, 3, **options, shard_weights: [4, 2, 1])
      expect(penalized.first - old.first).to be_empty
      expect(old.first - penalized.first).not_to be_empty
      [1, 2].each { |index| expect(old[index] - penalized[index]).to be_empty }
    end
  end

  it "matches the published HRW assignments for full and short scores with padded weights" do
    previous = ENV["POLYRUN_HRW_FAST_SCORE"]
    paths = Array.new(48) { |index| "case-#{index}" }
    [nil, "yes"].each do |mode|
      ENV["POLYRUN_HRW_FAST_SCORE"] = mode
      [nil, [1, 3, 2, 1]].each do |weights|
        expected = Array.new(4) { [] }
        paths.each do |path|
          index = (0...4).max_by do |shard|
            hex = Digest::SHA256.hexdigest("7\n#{path}\n#{shard}")
            score = (mode ? hex[0, 16] : hex).hex
            weights ? score.quo(weights.fetch(shard)) : score
          end
          expected[index] << path
        end
        strategy = weights ? "weighted_hrw" : "hrw"
        expect(partition(paths, 4, strategy: strategy, seed: 7, shard_weights: weights&.take(3))).to eq(expected)
      end
    end
  ensure
    ENV["POLYRUN_HRW_FAST_SCORE"] = previous
  end

  it "keeps uniform and proportional HRW placement even for very small positive weights" do
    paths = Array.new(32) { |index| "spec/#{index}.rb" }
    options = {strategy: "weighted_hrw", seed: 7}
    tiny = 2.0**-1000
    expect(partition(paths, 3, **options, shard_weights: [tiny] * 3))
      .to eq(partition(paths, 3, strategy: "hrw", seed: 7))
    expect(partition(paths, 3, **options, shard_weights: [tiny, 2 * tiny, 4 * tiny]))
      .to eq(partition(paths, 3, **options, shard_weights: [1, 2, 4]))
  end
end
