# rubocop:disable Polyrun/FileLength -- partition strategy matrix
require "spec_helper"

RSpec.describe Polyrun::Partition::Plan do
  it "applies current pins and serial rules even to balanced saved assignments" do
    plan = described_class.new(
      items: %w[b a c d], total_shards: 2, strategy: "stable_cost_binpack",
      costs: %w[a b c d].to_h { |path| [path, 1] },
      constraints: {pin: {"a" => 0}, serial_glob: ["b"], serial_shard: 1},
      stable_assignment: {"a" => 1, "b" => 0, "c" => 1, "d" => 0}
    )
    expect(plan.shard(0)).to contain_exactly("a", "d")
    expect(plan.shard(1)).to contain_exactly("b", "c")
    expect(plan.ordered_items).to eq(%w[a b c d])
  end

  it "rejects a pin outside the current layout even with a saved assignment" do
    plan = described_class.new(
      items: ["a"], total_shards: 1, strategy: "stable_cost_binpack", costs: {"a" => 1},
      constraints: {pin: {"a" => 1}}, stable_assignment: {"a" => 0}
    )
    expect { plan.manifest(0) }.to raise_error(Polyrun::Error, /out of range/)
  end

  it "honors relative file pins for normalized example locators under a symlink root" do
    Dir.mktmpdir do |dir|
      root = File.join(dir, "link")
      File.symlink(dir, root)
      plan = described_class.new(
        items: ["a.rb:10"], total_shards: 2, strategy: "cost_binpack", root: root,
        costs: {"a.rb:10" => 1}, timing_granularity: :example,
        constraints: {pin: {"a.rb" => 1}, serial_glob: ["**/*.rb"]}
      )
      expect(plan.shard(1)).to eq(["#{File.realpath(dir)}/a.rb:10"])
    end
  end

  it "orders equal file weights by path in reports regardless of assignment order" do
    plan = described_class.new(items: %w[z a], total_shards: 1, strategy: "preserve_order_round_robin")
    expect(plan.shard_file_weights(0)).to eq([["a", 0.0], ["z", 0.0]])
    expect(plan.shard_file_weights(0, limit: 1)).to eq([["a", 0.0]])
  end

  it "round-robin assigns stable sorted order" do
    plan = described_class.new(items: %w[c a b], total_shards: 2, strategy: "round_robin")
    expect(plan.shard(0)).to eq(%w[a c])
    expect(plan.shard(1)).to eq(%w[b])
  end

  it "random_round_robin is deterministic with seed (Fisher-Yates)" do
    a = described_class.new(items: (1..6).map(&:to_s), total_shards: 2, strategy: "random_round_robin", seed: 42)
    b = described_class.new(items: (1..6).map(&:to_s), total_shards: 2, strategy: "random_round_robin", seed: 42)
    expect(a.shard(0)).to eq(%w[1 6 5])
    expect(a.shard(1)).to eq(%w[2 3 4])
    expect(a.shard(0)).to eq(b.shard(0))
    expect(a.shard(1)).to eq(b.shard(1))
  end

  it "raises on invalid shard index" do
    plan = described_class.new(items: %w[a], total_shards: 1, strategy: "round_robin")
    expect { plan.shard(1) }.to raise_error(Polyrun::Error)
  end

  it "raises on unknown strategy" do
    plan = described_class.new(items: %w[a], total_shards: 1, strategy: "nope")
    expect { plan.ordered_items }.to raise_error(Polyrun::Error, /unknown partition strategy/)
  end

  it "manifest includes metadata" do
    plan = described_class.new(items: %w[x y], total_shards: 2, strategy: "round_robin")
    m = plan.manifest(0)
    expect(m["shard_total"]).to eq(2)
    expect(m["paths"]).to eq(["x"])
  end

  it "memoizes ordered_items across shard calls" do
    plan = described_class.new(items: %w[c b a], total_shards: 2, strategy: "round_robin")
    id1 = plan.ordered_items.object_id
    id2 = plan.ordered_items.object_id
    expect(id1).to eq(id2)
    plan.shard(0)
    plan.shard(1)
    expect(plan.ordered_items.object_id).to eq(id1)
  end

  it "round_robin partitions ordered_items across shards without overlap or gaps (mod_shards)" do
    items = (1..100).map { |i| format("p_%03d", i) }
    workers = 7
    plan = described_class.new(items: items, total_shards: workers, strategy: "round_robin")
    ordered = plan.ordered_items
    expect(ordered).to eq(items.sort)
    partitioned = workers.times.flat_map { |j| plan.shard(j) }
    expect(partitioned.size).to eq(ordered.size)
    expect(partitioned.tally).to eq(ordered.tally)
  end

  it "random_round_robin partitions ordered_items across shards without overlap or gaps" do
    items = (1..50).map { |i| format("p_%03d", i) }
    workers = 5
    plan = described_class.new(items: items, total_shards: workers, strategy: "random_round_robin", seed: 42)
    ordered = plan.ordered_items
    partitioned = workers.times.flat_map { |j| plan.shard(j) }
    expect(partitioned.size).to eq(ordered.size)
    expect(partitioned.tally).to eq(ordered.tally)
  end

  it "cost_binpack balances heavy file across shards (LPT greedy)" do
    costs = {"a" => 10.0, "b" => 5.0, "c" => 5.0}
    plan = described_class.new(
      items: %w[a b c],
      total_shards: 2,
      strategy: "cost_binpack",
      costs: costs
    )
    expect(plan.shard(0)).to eq(%w[a])
    expect(plan.shard(1)).to contain_exactly("b", "c")
    expect(plan.shard_weight_totals.sum).to be_within(0.001).of(20.0)
  end

  it "manifest includes shard_seconds for cost strategies" do
    plan = described_class.new(
      items: %w[x y],
      total_shards: 2,
      strategy: "binpack",
      costs: {"x" => 3.0, "y" => 1.0}
    )
    m = plan.manifest(0)
    expect(m["shard_seconds"]).to eq([3.0, 1.0])
  end

  it "raises when cost strategy is used without costs" do
    expect do
      described_class.new(items: %w[a], total_shards: 1, strategy: "cost_binpack", costs: nil)
    end.to raise_error(Polyrun::Error, /timing map/)
  end

  it "hrw assigns deterministically per path" do
    salt = "polyrun-hrw"
    a = Polyrun::Partition::Hrw.shard_for(path: "spec/a_spec.rb", total_shards: 3, seed: salt)
    b = Polyrun::Partition::Hrw.shard_for(path: "spec/a_spec.rb", total_shards: 3, seed: salt)
    expect(a).to eq(b)
    plan = described_class.new(items: %w[spec/a_spec.rb spec/b_spec.rb], total_shards: 3, strategy: "hrw", seed: nil)
    expect(plan.shard(a)).to include("spec/a_spec.rb")
  end

  it "hrw partitions all items across shards without overlap or gaps" do
    items = (1..50).map { |i| format("spec/p_%03d_spec.rb", i) }
    workers = 5
    plan = described_class.new(items: items, total_shards: workers, strategy: "hrw")
    partitioned = workers.times.flat_map { |j| plan.shard(j) }
    expect(partitioned.size).to eq(items.size)
    expect(partitioned.tally).to eq(items.tally)
  end

  it "weighted_hrw plan uses shard_weights" do
    path = "spec/file_0_spec.rb"
    uniform = described_class.new(items: [path], total_shards: 3, strategy: "hrw")
    weighted = described_class.new(
      items: [path],
      total_shards: 3,
      strategy: "weighted_hrw",
      shard_weights: [10.0, 1.0, 1.0]
    )
    u_shard = (0...3).find { |j| uniform.shard(j).include?(path) }
    w_shard = (0...3).find { |j| weighted.shard(j).include?(path) }
    expect(w_shard).not_to eq(u_shard)
  end

  it "stable_cost_binpack keeps balanced stable assignment within imbalance threshold" do
    root = Dir.pwd
    costs = {"a" => 5.0, "b" => 5.0}
    stable = {
      File.expand_path("a", root) => 0,
      File.expand_path("b", root) => 1
    }
    plan = described_class.new(
      items: %w[a b],
      total_shards: 2,
      strategy: "stable_cost_binpack",
      costs: costs,
      stable_assignment: stable,
      stable_imbalance_threshold: 1.30,
      root: root
    )
    expect(plan.shard(0)).to eq(%w[a])
    expect(plan.shard(1)).to eq(%w[b])
  end

  it "stable_cost_binpack falls back to LPT when stable assignment exceeds imbalance threshold" do
    root = Dir.pwd
    costs = {"a" => 10.0, "b" => 1.0, "c" => 1.0}
    stable = {
      File.expand_path("a", root) => 0,
      File.expand_path("b", root) => 0,
      File.expand_path("c", root) => 0
    }
    plan = described_class.new(
      items: %w[a b c],
      total_shards: 2,
      strategy: "stable_cost_binpack",
      costs: costs,
      stable_assignment: stable,
      stable_imbalance_threshold: 1.30,
      root: root
    )
    expect(plan.shard(0)).to eq(%w[a])
    expect(plan.shard(1)).to contain_exactly("b", "c")
  end

  it "cost_binpack uses per-example weights when timing_granularity is example (experimental)" do
    Dir.mktmpdir do |dir|
      a = "a_spec.rb:1"
      b = "b_spec.rb:2"
      c = "c_spec.rb:3"
      costs = {
        "#{File.expand_path("a_spec.rb", dir)}:1" => 10.0,
        "#{File.expand_path("b_spec.rb", dir)}:2" => 5.0,
        "#{File.expand_path("c_spec.rb", dir)}:3" => 5.0
      }
      root = File.expand_path(dir)
      plan = described_class.new(
        items: [a, b, c],
        total_shards: 2,
        strategy: "cost_binpack",
        costs: costs,
        root: dir,
        timing_granularity: :example
      )
      exp = lambda { |rel, line| Polyrun::Partition::TimingKeys.normalize_locator("#{rel}:#{line}", root, :example) }
      expect(plan.shard(0)).to eq([exp.call("a_spec.rb", 1)])
      expect(plan.shard(1)).to contain_exactly(exp.call("b_spec.rb", 2), exp.call("c_spec.rb", 3))
      m = plan.manifest(0)
      expect(m["timing_granularity"]).to eq("example")
    end
  end

  it "lazy_robin assigns like round_robin but emits shard_seconds" do
    costs = {"c" => 3.0, "a" => 1.0, "b" => 2.0}
    plan = described_class.new(items: %w[c a b], total_shards: 2, strategy: "lazy_robin", costs: costs)
    expect(plan.shard(0)).to eq(%w[a c])
    expect(plan.shard(1)).to eq(%w[b])
    expect(plan.manifest(0)["shard_seconds"]).to eq([4.0, 2.0])
  end

  it "preserve_order_round_robin keeps paths file order" do
    plan = described_class.new(items: %w[c a b], total_shards: 2, strategy: "preserve_order_round_robin")
    expect(plan.shard(0)).to eq(%w[c b])
    expect(plan.shard(1)).to eq(%w[a])
  end

  it "pins override LPT placement" do
    c = Polyrun::Partition::Constraints.new(
      pin_map: {"b" => 1},
      root: Dir.pwd
    )
    costs = {"a" => 100.0, "b" => 1.0, "c" => 1.0}
    plan = described_class.new(
      items: %w[a b c],
      total_shards: 2,
      strategy: "cost_binpack",
      costs: costs,
      constraints: c,
      root: Dir.pwd
    )
    expect(plan.shard(1)).to include("b")
  end

  it "serial_glob forces system specs onto serial_shard before LPT on free items" do
    Dir.mktmpdir do |dir|
      sys_rel = "spec/system/x_spec.rb"
      FileUtils.mkdir_p(File.join(dir, "spec", "system"))
      File.write(File.join(dir, sys_rel), "")
      other_rel = "spec/other_spec.rb"
      File.write(File.join(dir, other_rel), "")
      c = Polyrun::Partition::Constraints.from_hash({"serial_glob" => ["**/system/**"]}, root: dir)
      costs = {
        File.expand_path(sys_rel, dir) => 1.0,
        File.expand_path(other_rel, dir) => 10.0
      }
      plan = described_class.new(
        items: [sys_rel, other_rel],
        total_shards: 2,
        strategy: "cost_binpack",
        costs: costs,
        constraints: c,
        root: dir
      )
      expect(plan.shard(0)).to include(sys_rel)
    end
  end

  it "matches file-granularity timing costs when root path has a symlink segment" do
    Dir.mktmpdir do |outer|
      real = File.join(outer, "real")
      FileUtils.mkdir_p(File.join(real, "spec"))
      File.write(File.join(real, "spec", "a_spec.rb"), "")
      link = File.join(outer, "link")
      File.symlink(real, link)
      timing = File.join(real, "timing.json")
      File.write(timing, JSON.dump({"spec/a_spec.rb" => 4.5}))
      costs = described_class.load_timing_costs(timing, granularity: :file, root: link)
      plan = described_class.new(
        items: %w[spec/a_spec.rb],
        total_shards: 1,
        strategy: "cost_binpack",
        costs: costs,
        root: link
      )
      expect(plan.shard_weight_totals).to eq([4.5])
    end
  end
end
# rubocop:enable Polyrun/FileLength
